(ns cohost.hosts.vs
  "ValueScript as a cohost host. Every capability is VS machinery that already
   exists: the reader is vs.reader (its forms made data by the core's own
   form-value conversion), eval / load-string / in-ns / refer / require are the
   runtime compiler's (vs.repl.session, the `\" vs-repl\"` var the core's eval
   family calls), namespaces and vars are the program's own table (one registry:
   the session's defs and namespaces are interned there, vs.repl.eval
   mirror-def!), constructors and predicates are the core's, time and files are
   the WASI arms. Macro status is the analyzer's user-macro table: mark-macro!
   registers the var's name with a stamp and roots the var in a fn that answers
   the stamp (THE STAMP ARITY, analyzer.vs mx-var-fn), the shape a defmacro the
   analyzer compiles has; alter-var-root! keeps that stamp on a registered macro
   so cohost's expansion wrapper (boot.cljc wrap-macro) stays a macro."
  (:require [cohost.adapter :as adapter]
            [cohost.hosts.vs-core-fns :as core-fns]
            [clojure.string :as string]
            [clojure.edn]
            [vs.interop :as interop]
            [vs.reader :as rdr]))

;; ---------------------------------------------------------------------------
;; K6: a program's own object — a deftype's or a reify's instance: under the cohost core a vs.interop object, a map whose
;; :vs-type is "<ns>/<T>" (a record's is typed kind 1, a throwable's or a Java shim's :vs-type a class name: neither).
;; MEASURED (rec26, 891f4651ef8): instaparse.gll's Segment is such a map, of typed kind 0
(defn- user-inst? [x]
  ;; not `map?`: MEASURED (scratchpad rec27, d110fee30b8) (map? seg) is false for such an object, its (get seg :vs-type)
  ;; "instaparse.gll/Segment"
  ;; such an object is a map block or a struct: any other value is answered by the two block tests, no lookup. This is
  ;; asked at every member call (dot$<m>, host-object?). MEASURED before (2026-12-24, pair 7f39dc69): 4,500 ns on a
  ;; transient, of (conj! t x)'s 7,000; 35 ns after
  (and (if (vs.core/rt-map? x) true (vs.core/prog-h-struct? x))
       (let [t (get x :vs-type)] (and (string? t) (string/includes? t "/")))
       (not= 1 (vs.core/rt-typed-kind x))))
;; does that object's class define member nm (its own Java method, never java.lang.Object's)? Not a protocol's dot
;; method: MEASURED (scratchpad rec26, b8694db0371) the shim's own Matcher record then took `.lookingAt` from the
;; adapter — "No matching field found: lookingAt for class cohost.shim.Matcher" — and every regexp parse threw it
(defn- user-member? [x nm]
  (some? (interop/-own-method (interop/class-name-of x) nm)))
;; K6: vs.interop's reflector, for an object the shim made (a :vs-type in cohost's own namespaces: its Matcher, SB,
;; Iter …) and a member its class does not register: the shim's -<member>, from the shim's own table. Code outside
;; cohost.core calls (.lookingAt m) through that reflector, not through the shim's dot$ dispatchers.
(def ^:private shim-members (atom {}))
(defn- shim-member [obj nm args]
  (let [t (get obj :vs-type)]
    ;; a stock multimethod (cohost.shim/new-MultiFn) is a fn the shim knows by its own test (-vs-multifn?, the
    ;; shim's multifn?*): (.addMethod ^clojure.lang.MultiFn mf dv f) answers the shim's MultiFn members too.
    ;; MEASURED before (`vs run` usermanager, run 32): clojure.java.data's defnumbers threw "No matching method
    ;; addMethod found taking 2 args for class clojure.lang.AFunction" (RUN-TRIP form 3108); a test of its
    ;; :cohost.shim/multifn metadata did not answer (run 33, the same stop): under the program's core the multimethod
    ;; carries none (a probe program, `(keys (meta tm))` nil), its state is in the shim's mf-states
    (if (or (and (string? t) (string/starts-with? t "cohost."))
            (and (fn? obj) (let [p (get @shim-members '-vs-multifn?)] (and (fn? p) (p obj)))))
      ;; the shim's own table of its methods, by -<nm> (cohost.shim/members, handed over as the shim loads). A
      ;; lookup of -<nm> by name found its Var but not always its definition: VS's session links what linked code
      ;; names, and only the reflector named it (MEASURED before, K6 rec29: cohost.shim/-lookingAt thrown by name)
      (let [f (get @shim-members (symbol (str "-" nm)))]
        (if (fn? f) (apply f obj args) :vs-no-field))
      :vs-no-field)))
(vs.core/rt-var-set! " vs-shim-member" shim-member)

;; ---------------------------------------------------------------------------
;; the core's vars, rooted: VS resolves a core var by name at run time (ns-resolve, resolve) to a var with no root —
;; `@(resolve 'inc)` is nil (MEASURED 2026-11-06) — while a fn referenced by name in compiled code is the value. The
;; host's core is the program's own table (one registry), so each name of cohost.hosts.vs-core-fns (the vocabulary's
;; fns, generated) roots its var once, at install; resolve-core answers only those names and the analyzer's own
;; macros, so a name VS lacks (bigdec, rationalize) boots stock's definition, as cohost's policy expects.

;; THE PROGRAM'S BINDINGS (clojure.main/with-bindings): a Clojure script runs inside a binding of the vars a script
;; may set! — so a library's top-level (set! *warn-on-reflection* true) (clojure.core.reducers, ring, next.jdbc) sets
;; the program's binding. The load pushes that frame once, each var bound to its current value, never popped: the
;; program's whole run is inside it, as a script's is inside clojure.main's. *ns* is left to VS's own current
;; namespace, *1 *2 *3 *e to a REPL. MEASURED before (rec3, clojure.core.reducers alone, 2026-12-15): RUN-TRIP form 14
;; "Can't change/establish root binding of: *warn-on-reflection* with set". Pushed here, by the load's one record that
;; resolves core Vars by name (release/caps/cohost/hosts.vs.caps.edn's :dynamic-records), not by a record of its own
;; THE NAMESPACE FNS: the namespace and var fns VS defines that the vocabulary's list leaves out (its generator reads the
;; REPL vocabulary, which names none of them). Rooted and answered like the list's, so the shim's Namespace and Var
;; stand-ins (Namespace-find, -getMappings, -unmap, Compiler-maybeResolveIn, …: `(host-fn 'find-ns …)`) take VS's own,
;; and a namespace's map, resolve and find-var read VS's namespaces. MEASURED before (2026-12-20 7:00 PM ET, `vs run
;; test/vs/pkt_d1_ns_test.vs` on the default core, pair e08b72a305d97469): 35 passed, 11 failed — find-var threw
;; "cohost.shim: find-ns is not available on this host", (get (ns-map *ns*) 'inc) and (resolve 'inc) were nil
(def ^:private ns-fns
  {"alias" alias "all-ns" all-ns "create-ns" create-ns "find-ns" find-ns "intern" intern "ns-map" ns-map
   "ns-name" ns-name "ns-resolve" ns-resolve "ns-unmap" ns-unmap "remove-ns" remove-ns "var-set" var-set})

;; THE RUNTIME VARS' ROOTS: the dynamic vars the JVM's runtime creates (cohost.policy runtime-vars) that cohost.core
;; refers from VS read as VS compiles them, but VS's resolve answers a var with no root for three of them, so the
;; referred var read nil. Rooted here with VS's own values, as the fns are. MEASURED before (2026-12-20 7:05 PM ET, `vs run
;; test/vs/pkt_a5_dynamic_test.vs` on the default core): 71 passed, 3 failed — *print-meta*, *data-readers* and *assert*
;; read nil; `vs -e` on VS's core: (var-get (ns-resolve 'clojure.core '*assert*)) nil
(def ^:private runtime-roots
  {"*print-meta*" *print-meta* "*data-readers*" *data-readers* "*assert*" *assert*})

(defn- root-core-vars! []
  (doseq [[n f] (merge core-fns/fns ns-fns runtime-roots)]
    (when-let [v (ns-resolve 'clojure.core (symbol n))]
      (when (nil? (var-get v)) (alter-var-root v (constantly f)))))
  (let [m (reduce (fn [m s]
                    (let [v (ns-resolve 'clojure.core s)]
                      (if (and v (var? v)) (assoc m v (adapter/try-all (fn [] (var-get v)) (fn [_] nil))) m)))
                  {}
                  '[*warn-on-reflection* *unchecked-math* *math-context* *print-meta* *print-length* *print-level*
                    *data-readers* *default-data-reader-fn* *command-line-args* *assert*])]
    (when (seq m) (push-thread-bindings m))))

(defn- core-macro? [sym] (boolean (vs.macros/builtin-macro-name? (name sym))))

(defn- resolve-core [sym]
  (when (or (contains? core-fns/fns (name sym)) (contains? ns-fns (name sym)) (core-macro? sym))
    (ns-resolve 'clojure.core sym)))

(defn- macro-var? [v]
  (or (true? (:macro (meta v)))
      (and (= 'clojure.core (:ns (meta v))) (core-macro? (:name (meta v))))
      ;; a macro VS's own defmacro made (the boot's :defmacro style): the analyzer's user-macro table names it, its
      ;; var carries no :macro meta — MEASURED 2026-11-07: stock `when` and `lazy-seq` booted unmarked, never wrapped,
      ;; so their expansions reached the compiler uncodemodded (`(new clojure.lang.LazySeq …)`)
      (some? (vs.analyzer/mx-lookup (str (:ns (meta v)) "/" (:name (meta v)))))))

;; ---------------------------------------------------------------------------
;; forms: the reader's form values as data (symbol metadata rides along)

;; `#_` discards are removed from the text first: VS's run-time reader (vs.reader, the corpus reader a program carries)
;; mis-reads a discarded number, string or list inside a collection — `(vs.reader/read-string-all "(do #_1 2)" nil)`
;; answers a form whose form-count trips, where `#_x` (a symbol) reads right and the compiler's own reader reads every
;; discard right (MEASURED 2026-11-06 on main's builder; docs/vs-cohost/STATUS.md names it). Stock core.clj's `for`
;; carries two (`#_"not the inner-most loop"`). The scan is the reader's own token rules: strings, character
;; literals, comments, the delimiters; a discarded form's own discards are skipped with it.
(defn- vskip-string [cs i n]                     ;; i at the opening quote -> the index after the closing one
  (loop [i (inc i)]
    (cond (>= i n) n
          (= (nth cs i) \\) (recur (+ i 2))
          (= (nth cs i) \") (inc i)
          :else (recur (inc i)))))
(defn- vskip-ws [cs i n]
  (loop [i i] (if (and (< i n) (let [c (nth cs i)] (or (= c \space) (= c \newline) (= c \tab) (= c \return) (= c \,)))) (recur (inc i)) i)))
(defn- vskip-token [cs i n]
  (loop [i i] (if (and (< i n) (let [c (nth cs i)] (not (or (= c \space) (= c \newline) (= c \tab) (= c \return) (= c \,)
                                                              (= c \() (= c \)) (= c \[) (= c \]) (= c \{) (= c \}) (= c \") (= c \;)))))
                (recur (inc i)) i)))
(declare vskip-form)
(defn- vskip-coll [cs i n]                       ;; i at the opener -> the index after its closer
  (loop [i (inc i)]
    (if (>= i n) n
      (let [c (nth cs i)]
        (cond (or (= c \)) (= c \]) (= c \})) (inc i)
              (= c \;) (recur (loop [j i] (if (and (< j n) (not= (nth cs j) \newline)) (recur (inc j)) j)))
              (or (= c \space) (= c \newline) (= c \tab) (= c \return) (= c \,)) (recur (inc i))
              :else (recur (vskip-form cs i n)))))))
(defn- vskip-form [cs i n]                       ;; i at a form's first char -> the index after it
  (let [c (nth cs i)]
    (cond (= c \") (vskip-string cs i n)
          (= c \\) (vskip-token cs (+ i 2) n)
          (= c \;) (loop [j i] (if (and (< j n) (not= (nth cs j) \newline)) (recur (inc j)) j))
          (or (= c \() (= c \[) (= c \{)) (vskip-coll cs i n)
          (and (= c \#) (< (inc i) n) (= (nth cs (inc i)) \_)) (vskip-form cs (vskip-ws cs (+ i 2) n) n)
          (and (= c \#) (< (inc i) n) (= (nth cs (inc i)) \")) (vskip-string cs (inc i) n)
          (and (= c \#) (< (inc i) n) (or (= (nth cs (inc i)) \() (= (nth cs (inc i)) \{))) (vskip-coll cs (inc i) n)
          (or (= c \') (= c \`) (= c \~) (= c \@) (= c \^) (= c \#)) (vskip-form cs (vskip-ws cs (inc i) n) n)
          :else (vskip-token cs i n))))
(defn strip-discards
  "src without its #_ discards: ONE pass over the source as a vector of its characters (a vector's nth is O(1); a VS
   string's nth, count and indexOf each walk the string, so a per-character or per-event walk of a 300 KB source over
   the string is O(n^2) — MEASURED 2026-11-07, a 40 KB slice past 90 s either way), the segments between discards
   cut from the original by index (core.clj holds two)."
  [s]
  (let [cs (vec s) n (count cs)]
    (loop [i 0 seg 0 segs []]
      (if (>= i n)
        (apply str (conj segs (subs s seg n)))
        (let [c (nth cs i)]
          (cond
            (= c \") (recur (vskip-string cs i n) seg segs)
            (= c \;) (recur (loop [j i] (if (and (< j n) (not= (nth cs j) \newline)) (recur (inc j)) j)) seg segs)
            (= c \\) (recur (+ i 2) seg segs)
            (and (= c \#) (< (inc i) n) (= (nth cs (inc i)) \_))
            (let [e (vskip-form cs (vskip-ws cs (+ i 2) n) n)] (recur e e (conj segs (subs s seg i))))
            :else (recur (inc i) seg segs)))))))

(defn- read-forms [src cb]
  (doseq [f (rdr/read-string-all (strip-discards src) nil)]
    (cb (vs.core/prog-h-misc-form-val f))))

;; ---------------------------------------------------------------------------
;; namespaces: the runtime compiler's verbs through eval; the program's table
;; for every read (one registry)

(defn- q [x] (list 'quote x))

(defn- current-ns [] (symbol (str (eval '*ns*))))

(defn- with-ns [ns-sym thunk]
  (let [prev (current-ns)]
    (in-ns ns-sym)
    (try (thunk) (finally (in-ns prev)))))

(defn- ensure-bare-ns! [ns-sym]
  (with-ns (current-ns)
    (fn [] (eval (list 'ns ns-sym '(:refer-clojure :only [])))))
  (the-ns ns-sym))

;; the core as the session names it (vs.core) and as the program's table names it (clojure.core) are one core
(def ^:private session-core 'vs.core)

(defn- refer-from-core! [into-ns sym]
  (with-ns into-ns (fn [] (eval (list 'refer (q session-core) :only (q [sym]))))))

(defn- refer-all! [into-ns from-ns]
  (with-ns into-ns (fn [] (eval (list 'refer (q from-ns))))))

(defn- refer! [into-ns from-ns {:keys [only exclude rename]}]
  (with-ns into-ns
    (fn [] (eval (concat (list 'refer (q from-ns))
                         (when only [:only (q (vec only))])
                         (when exclude [:exclude (q (vec exclude))])
                         (when rename [:rename (q rename)]))))))

(defn- alias! [into-ns a target]
  (with-ns into-ns (fn [] (eval (list 'alias (q a) (q target))))))

(defn- require-host! [lib] (eval (list 'require (q lib))))

;; ---------------------------------------------------------------------------
;; macro status: the analyzer's user-macro table + THE STAMP ARITY

(defn- var-qname [v] (str (:ns (meta v)) "/" (:name (meta v))))

(defn- stamped
  "f answering stamp when called with the one argument nil (mx-var-fn's check), f otherwise."
  [f stamp]
  (fn
    ([x] (if (nil? x) stamp (f x)))
    ([a b] (f a b))
    ([a b & more] (apply f a b more))))

(defn- mark-macro! [v]
  (let [qn (var-qname v)
        stamp (vs.analyzer-scope/-name-hash qn)]
    ;; a var with no fn root is one of the analyzer's own macros taken from the host (cohost interns the host's
    ;; macro var and marks it): the analyzer expands it by name already; registering it would route the call to nil
    (when (fn? (var-get v))
      (vs.analyzer/mx-register! qn stamp)
      (alter-var-root v (fn [f] (stamped f stamp))))
    (alter-meta! v assoc :macro true)
    v))

(defn- alter-var-root! [v f]
  (alter-var-root v f)
  (let [stamp (vs.analyzer/mx-lookup (var-qname v))]
    (when-not (nil? stamp)
      (alter-var-root v (fn [g] (stamped g stamp)))))
  v)

;; ---------------------------------------------------------------------------
;; regex: cohost.shim's java.util.regex.Matcher (and through it cohost.core's re-find, re-matches, re-seq, re-groups)
;; asks the host for a match at or after an index. VS's engine walks matches as Java's sequential find does (re-seq);
;; a match's start is read from clojure.string/split's parts over the same walk (VS's java.util.regex.Matcher -walk), so
;; positions are exact and in the units count and subs read. MEASURED before (K6, 2026-12-05): with the adapter's
;; default, a front compiled on THE DEFAULT CORE stopped at its first regex: "cohost: this host provides no :re-find-at".

(defn- re-walk
  "every match of re in s from index base on, left to right, as [start end [group0 group1 ...]]"
  [re s base]
  (let [sub (if (zero? base) s (subs s base))
        ms (re-seq re sub)]
    (if (nil? ms)
      []
      (let [ms (vec ms)
            parts (string/split sub re -1)
            n (count ms)
            skip0 (< (count parts) (inc n))]                 ; a zero-width match at 0 makes no leading empty part
        (loop [k 0 pos 0 pi 0 out []]
          (if (>= k n)
            out
            (let [m (nth ms k)
                  g (if (string? m) [m] (vec m))
                  z (and skip0 (zero? k))
                  start (if z 0 (+ pos (count (nth parts pi))))
                  end (+ start (count (first g)))]
              (recur (inc k) end (if z pi (inc pi)) (conj out [(+ base start) (+ base end) g])))))))))

;; the last subject's walk: the shim's finds over one string ask for each match in turn
(def ^:private re-walk-last (atom nil))

(defn- re-find-at
  "the first match of re in s at or after from, [start end groups], or nil: the whole subject's walk (cached), each
   find a binary search of it; a from inside one of its matches (find(int) after a reset, not the sequential walk)
   walks from that index on"
  [re s from]
  (let [c @re-walk-last
        w (if (and c (identical? re (nth c 0)) (identical? s (nth c 1)))
            (nth c 2)
            (let [w (re-walk re s 0)] (reset! re-walk-last [re s w]) w))
        n (count w)
        i (loop [lo 0 hi n]
            (if (< lo hi)
              (let [mid (quot (+ lo hi) 2)]
                (if (< (nth (nth w mid) 0) from) (recur (inc mid) hi) (recur lo mid)))
              lo))
        prev (when (pos? i) (nth w (dec i)))]
    (if (and prev (< from (nth prev 1)))
      (first (re-walk re s from))
      (when (< i n) (nth w i)))))

;; Matcher.lookingAt: one search of re anchored at the subject's start, ^(?:re). The anchored regex is made once per
;; source; under (?x) a `#` comment runs to the line's end, so a newline closes re before the group does (re-group-count's
;; reason). MEASURED before (K6, 2026-12-17, scratchpad rec44): the adapter's default asked re-find-at from 0, which
;; walks every match of the subject (re-walk), per ask: instaparse's parser asks at each position of a fresh subsequence,
;; 500 asks over 1,380 characters 5.8 s, and instaparse.abnf's parser built at load cost +6,272 pages and 254 s
(def ^:private re-anchored-of (atom {}))

(defn- re-looking-at [re s]
  (let [src (str re)
        a (or (get @re-anchored-of src)
              (let [a (re-pattern (str "^(?:" src (if (string/includes? src "(?x)") "\n" "") ")"))]
                (swap! re-anchored-of assoc src a)
                a))
        m (re-find a s)]
    (when-not (nil? m)
      (let [g (if (string? m) [m] (vec m))]
        [0 (count (first g)) g]))))

(def ^:private re-groups-of (atom {}))

(defn- re-group-count
  "the capturing groups of re, as the engine counts them: (?:re)| matches \"\" with every group unmatched. A newline
   closes re before the group does: under (?x) a `#` comment runs to the line's end. MEASURED before (K6, scratchpad
   rec34): instaparse.cfg's regexes, each `<re>(?x) #<comment>`, threw \"Unclosed group\" at their first re-find"
  [re]
  (let [src (str re)]
    (or (get @re-groups-of src)
        (let [m (re-matches (re-pattern (str "(?:" src "\n)|")) "")
              k (if (string? m) 0 (dec (count m)))]
          (swap! re-groups-of assoc src k)
          k))))

;; ---------------------------------------------------------------------------
;; eval without the runtime compiler. A static artifact — and THE SESSION, whose image compiles a program's forms and
;; runs its macros — sets no " vs-repl" var, so VS's eval raises UnsupportedOperationException (core.vs prog-h-repl).
;; A form whose value needs no compile is still eval's to answer: a constant, a quoted form, a symbol (its var's value),
;; (var s), if, do, a collection of such forms, and a call of a function by such forms. MEASURED before (K6, usermanager
;; run 11, 2026-12-08 ~9:40 PM ET): instaparse.auto-flatten-seq's compile-if macro evals
;; `(resolve 'clojure.core/mix-collection-hash)` while it expands, and THE SESSION refused the form "eval needs the REPL".
;; Anything else (fn, let, def, a macro call) needs the compiler: eval raises as before.

;; Top-level fns, no letfn: THE SESSION's image could not call letfn's `ev` by value. MEASURED before (K6, 2026-12-09
;; ~10:10 AM ET, a macro doing (eval '(inc 1)) on the default core): `E … 2 … clo-61bc1389f2c1a432` — the mapv over the
;; call's args reached `ev` as a value, and that closure did not resolve in the session.
(declare data-ev)

(defn- data-head-fn
  "the fn a call's head names, or (fail)"
  [h fail]
  (let [v (when (symbol? h) (resolve h))]
    (cond (or (special-symbol? h) (and (var? v) (macro-var? v))) (fail)
          ;; resolve and ns-resolve are called here, not by value: THE SESSION's image has no value of them to call.
          ;; MEASURED before (K6, 2026-12-09 ~10:35 AM ET): ((var-get (resolve 'resolve)) 'clojure.core/inc) in a macro
          ;; tripped `E … 2 … resolve` — instaparse's compile-if evals (resolve 'clojure.core/mix-collection-hash)
          (contains? #{'resolve 'clojure.core/resolve} h) (fn [s] (resolve s))
          (contains? #{'ns-resolve 'clojure.core/ns-resolve} h) (fn ([n s] (ns-resolve n s)) ([n e s] (ns-resolve n e s)))
          (symbol? h) (let [f (if (var? v) (var-get v) v)] (if (ifn? f) f (fail)))
          :else (let [f (data-ev h fail)] (if (ifn? f) f (fail))))))

(defn- data-ev
  "x's value when it needs no compile; (fail) otherwise"
  [x fail]
  (cond
    (symbol? x) (if (special-symbol? x)
                  (fail)
                  (let [v (resolve x)] (cond (var? v) (var-get v) (some? v) v :else (fail))))
    (seq? x) (if (empty? x)
               x
               (let [h (first x)]
                 (cond (= h 'quote) (second x)
                       (= h 'var) (or (resolve (second x)) (fail))
                       (= h 'if) (if (data-ev (second x) fail) (data-ev (nth x 2 nil) fail) (data-ev (nth x 3 nil) fail))
                       (= h 'do) (loop [ys (rest x) r nil] (if (seq ys) (recur (rest ys) (data-ev (first ys) fail)) r))
                       :else (let [f (data-head-fn h fail)]
                               (apply f (loop [ys (rest x) acc []] (if (seq ys) (recur (rest ys) (conj acc (data-ev (first ys) fail))) acc)))))))
    (record? x) x
    (vector? x) (loop [ys (seq x) acc []] (if ys (recur (next ys) (conj acc (data-ev (first ys) fail))) acc))
    (map? x) (loop [es (seq x) acc {}] (if es (let [[k v] (first es)] (recur (next es) (assoc acc (data-ev k fail) (data-ev v fail)))) acc))
    (set? x) (loop [ys (seq x) acc #{}] (if ys (recur (next ys) (conj acc (data-ev (first ys) fail))) acc))
    :else x))

(defn- data-eval
  "form's value when it needs no compile; (fail) otherwise"
  [form fail]
  (data-ev form fail))

(defn- host-eval
  "Clojure's eval: the runtime compiler's when the artifact carries it, else data-eval, else the compiler's refusal"
  [form]
  (if (vs.core/rt-nil? (vs.core/rt-var-find " vs-repl"))
    (data-eval form (fn [] (eval form)))
    (eval form)))

(def adapter
  {:name :vs
   :core-ns 'clojure.core
   :catch-all 'Throwable
   :read-forms read-forms
   :ensure-bare-ns! ensure-bare-ns!
   :refer-from-core! refer-from-core!
   :refer-all! refer-all!
   :refer! refer!
   :alias! alias!
   :require-host! require-host!
   :resolve-core resolve-core
   :macro-var? macro-var?
   ;; one lookup: VS's ns-resolve answers an interned name with one map get on the namespace's own interns (vs.core
   ;; prog-h-resolve-in); a referred or core name answers a var of another namespace, excluded by its :ns. MEASURED
   ;; before (atom.broker docs/vs-cohost/perf/probe-boot-cost.repl, 617 interns): (get (ns-interns ns) sym) 79 ms a
   ;; call, where ns-interns alone is 13 ms — the whole map built and walked for one name.
   :interned-var (fn [ns-sym sym]
                   (when (find-ns ns-sym)
                     (let [v (ns-resolve ns-sym sym)]
                       (when (and v (var? v) (= (str ns-sym) (str (:ns (meta v))))) v))))
   :ns-interns (fn [ns-sym] (ns-interns ns-sym))
   :ns-public-names (fn [ns-sym] (set (keys (ns-publics ns-sym))))
   :intern! (fn [ns-sym sym v] (intern ns-sym sym v))
   ;; every VS value is the host's own data: no VS instance answers a member of its own (:user-type? is the adapter's
   ;; default, false), so the shim's dot$m dispatcher may skip its type lookup — MEASURED before (atom.broker
   ;; docs/vs-cohost/STATUS.md 2026-11-07 5:35 PM ET, WORKPROBE): `dot$nth` 34.9 µs a call where the stock `nth` it
   ;; wraps is 1.2 — host-object? took x's class and a map lookup at every call
   :host-data? (fn [x] (not (user-inst? x)))
   ;; K6: a deftype or reify instance a program defines is the program's own object: (.m x …) reaches its class's
   ;; member first (Clojure's reflector), the shim's method only when it has none — and instance? of an interface it
   ;; names is the class's. MEASURED before (`vs run`, scratchpad rec26): instaparse.gll's Segment, a deftype over
   ;; CharSequence, answered `.charAt` through the shim's String method ("nth: can't apply to object"), `(str seg)`
   ;; as its fields' map, and `re-matcher` over it "class class instaparse.gll.Segment cannot be cast to class
   ;; java.lang.CharSequence", so `instaparse.core/parser` threw it for every grammar
   :user-type? user-inst?
   :invoke-member (fn [x nm args absent]
                    (if (user-member? x nm) (interop/invoke* x nm (vec args)) absent))
   :shim-members! (fn [m] (reset! shim-members m))
   ;; a program's own object answers by its class; any other value only for java.lang.Class (:host-class's one token),
   ;; as the adapter's default answers: (instance? java.lang.Class x). MEASURED before (dev image
   ;; 49864fb6c9476cf4-8dd38aabba40ba66, scratchpad rec39): `(class? (resolve 'Byte))` false — this fn answered for user
   ;; types only — and usermanager's run 17 stopped at clojure.java.data's defnumbers, form 2933
   :host-instance? (fn [token x] (if (user-inst? x)
                                   (interop/instance-of? (str token) x)
                                   (if (= token 'java.lang.Class) (interop/class?* x) false)))
   ;; a VS class value — `(resolve 'Byte)`, `Long` — is the host's java.lang.Class: the shim's class? (class-token?) knows
   ;; only the tokens, so its instance? asks the host here (adapter host-instance?). MEASURED before (usermanager's
   ;; `vs run` on the cohost default core, form 2605): clojure.java.data's defnumbers stopped `Assert failed: (class?
   ;; box-cls)`, box-cls `(resolve 'Byte)`, while VS's own class? of it answered true
   :host-class (fn [token] (when (= token 'java.lang.Class) java.lang.Class))
   :current-ns current-ns
   :with-ns with-ns
   :set-current-ns! (fn [ns-sym] (in-ns ns-sym) nil)
   :eval host-eval
   :macroexpand-1 (fn [form] (macroexpand-1 form))
   :mark-macro! mark-macro!
   :alter-var-root! alter-var-root!
   ;; VS's arrays are mutable (to-array, aset) and java.util.Arrays/sort takes a comparator: MEASURED 2026-11-07
   :sort-array! (fn [arr cmp] (java.util.Arrays/sort arr cmp) arr)
   ;; a direct two-arity call: a core fn VALUE of a name the template core does not carry (alter-meta! is a lib member)
   ;; serves one arity in compiled code — MEASURED 2026-11-07, `(apply alter-meta! h f args)` threw past two args
   :alter-var-meta! (fn [h f & args] (alter-meta! h (fn [m] (apply f m args))))
   ;; Var.set and the thread-binding test by the host's own Var (vs.core var-set / thread-bound?): cohost's -set
   ;; refused every set! with the defaults (never thread-bound). MEASURED before (K6, 2026-12-15, `vs run` of a
   ;; program requiring clojure.core.reducers): RUN-TRIP form 14 "Can't change/establish root binding of:
   ;; *warn-on-reflection* with set"
   :var-thread-bound? (fn [h] (thread-bound? h))
   :var-set! (fn [h v] (var-set h v) v)
   :var-raw-root (fn [v] (var-get v))
   :var-bound? (fn [v] (adapter/try-all (fn [] (var-get v) true) (fn [_] false)))
   :namespace? (fn [x] (instance? clojure.lang.Namespace x))
   :var? (fn [x] (instance? clojure.lang.Var x))
   :lazy-seq (fn [f] (lazy-seq* f))
   :delay (fn [f] (delay* f))
   :exception? (fn [x] (instance? Throwable x))
   ;; the shim's raises are VS's own throwables ({:vs-type "<fqcn>" :message m}, vs.core prog-h-throwable), so a
   ;; `catch` selects them by class, as the JVM does. MEASURED before (pkt_d1_ns under `vs run`, pair e08b72a305d97469):
   ;; (try (find-var 'inc) (catch IllegalArgumentException e (ex-message e))) threw "Symbol must be namespace-qualified"
   ;; past the catch — the shim raised an ex-info carrying {:cohost/class …}, which no class catch matches
   :new-exception (fn [klass msg cause]
                    (let [t (vs.core/prog-h-throwable (str klass) msg)]
                      (if (some? cause) (assoc t :cause cause) t)))
   :exception-class (fn [e] (let [t (get e :vs-type)] (if (string? t) (symbol t) 'RuntimeException)))
   ;; a value VS tags with its clojure.lang class ({:vs-type "clojure.lang.Var$Unbound" :var v}, vs.core
   ;; prog-h-unbound): class-of answers that class, not the map's. MEASURED before (pkt_d1_var_surface under `vs run`):
   ;; (.getName (class (var-get #'*vub*))) "clojure.lang.PersistentArrayMap". A throwable's class is class-of's own arm
   :tagged-class (fn [x]
                  (let [t (get x :vs-type)]
                    (when (and (string? t) (string/starts-with? t "clojure.lang.")
                               (not (string/ends-with? t "Exception")) (not (string/ends-with? t "ExceptionInfo"))
                               (not (string/ends-with? t "Error")))
                      (symbol t))))
   :transient? (fn [x] (transient? x))
   :lazy-seq? (fn [x] (instance? clojure.lang.LazySeq x))
   :atom? (fn [x] (atom? x))
   :delay? (fn [x] (delay? x))
   :reduced? (fn [x] (reduced? x))
   ;; a plain atom answers without the class walk: (instance? clojure.lang.IDeref a) is class-name-of's arms and a
   ;; supers lookup. MEASURED before (2026-12-20, usermanager's launch, gdb samples of instaparse.abnf's load):
   ;; cohost.core/deref's instance? test of every @a took that walk
   :deref? (fn [x] (or (atom? x) (instance? clojure.lang.IDeref x)))
   :pending? (fn [x] (instance? clojure.lang.IPending x))
   :char? (fn [x] (char? x))
   :regex? (fn [x] (instance? java.util.regex.Pattern x))
   :uuid? (fn [x] (uuid? x))
   :sorted? (fn [x] (sorted? x))
   :multifn? (fn [x] (instance? clojure.lang.MultiFn x))
   ;; a multimethod is VS's own (defmulti makes the kernel's mfn block, its methods in its one state atom), so the
   ;; shim's MultiFn members (prefer-method, methods, get-method, remove-method, remove-all-methods, .addMethod …)
   ;; are VS's fns over it. MEASURED before (`vs run` usermanager, run 36b): clojure.java.data's
   ;; (prefer-method from-java ::do-not-convert Object) threw a NullPointerException (RUN-TRIP form 3118): the shim
   ;; swapped its own state atom, which a VS multimethod has none of. :reset (remove-all-methods) is an op the shim's
   ;; -reset sends a host multifn beside the contract's six (cohost.adapter :multifn-op)
   :multifn-op (fn [mf op args]
                 (case op
                   :add (defmethod-add mf (nth args 0) (nth args 1))
                   :remove (remove-method mf (nth args 0))
                   :get (get-method mf (nth args 0))
                   :table (methods mf)
                   :prefer (prefer-method mf (nth args 0) (nth args 1))
                   :prefers (prefers mf)
                   :reset (remove-all-methods mf)))
   :nano-time (fn [] (System/nanoTime))
   :current-time-millis (fn [] (System/currentTimeMillis))
   :math-ceil (fn [x] (Math/ceil x))
   :math-floor (fn [x] (Math/floor x))
   :math-sqrt (fn [x] (Math/sqrt x))
   :parse-double (fn [s] (Double/parseDouble s))
   ;; MEASURED before (2026-12-24, pair 7f39dc69, `vs run`): (parse-long "125") on the default core 14,091 ns, 80 on VS's
   :parse-long parse-long
   :nan? (fn [x] (and (number? x) (Double/isNaN (double x))))
   :infinite? (fn [x] (and (number? x) (Double/isInfinite (double x))))
   :format (fn [fmt & args] (apply format fmt args))
   :index-of (fn [s sub from] (.indexOf s sub from))
   :upper-case (fn [s] (string/upper-case s))
   :lower-case (fn [s] (string/lower-case s))
   :re-find-at re-find-at
   :re-looking-at re-looking-at
   :re-match-full (fn [re s] (let [m (re-matches re s)] (when-not (nil? m) [0 (count s) (if (string? m) [m] (vec m))])))
   :re-group-count re-group-count
   ;; the core's edn reader by its member name (core.vs prog--clojure-edn--read-string--&, one param: the call's args
   ;; as a vector). `clojure.edn/read-string` reaches it only through a program link's step (0b) (boot.vs st_pfind);
   ;; THE SESSION's dev image is a :redef pair link, whose alias step (3) found only vs.reader/read-string, not callable
   ;; at two. MEASURED before (K6 handoff Open 3, the dev image's link): one unresolved callee, `clojure.edn/read-string`
   ;; in clo-4cb31c86f1c41aee (this fn)
   :edn-read-string (fn [opts s] (vs.core/prog--clojure-edn--read-string--& [opts s]))
   :slurp (fn [path] (slurp path))
   :spit (fn [path s] (spit path s))})

;; THE INSTALL IS A VALUE DEF, so a compile loads it: THE SESSION loads a value def before the next form (Clojure's load
;; rule, vs.analyzer/ses-load-now?) but runs no top-level call — so a bare (adapter/install! adapter) never ran in a
;; compile, and cohost.shim's (def h-char? (host/capability :char?)), a value def the compile does load, threw.
;; MEASURED before (K6, 2026-12-14 8:16 and 8:44 PM ET, eve-mint of the family on main's dev image 427bca2a, VS_CORE=vs):
;; `E 917 3133 5 … cohost: no host adapter installed` at cohost.shim/h-char?, the install's request 2220 run never
;; (V/T/P rows, no L row). A program's run is unchanged: its top-level forms run in order, these two among them.
(def ^:private core-vars-rooted (root-core-vars!))
(def ^:private installed-adapter (adapter/install! adapter))

