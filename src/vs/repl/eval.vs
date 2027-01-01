(ns vs.repl.eval
  "vs.repl.eval — the REPL's evaluator: the analyzer's output, evaluated in the running instance
   (vs/repl/REPL-DECISIONS.md ruling 1).

   A REPL input goes through the compiler's own front end — vs.reader → vs.analyzer (macroexpansion,
   destructuring, symbol and namespace resolution: the compiler's language) — and this namespace compiles each
   resulting node ONCE into a closure (fn [env] value), one compiler per analyzer op (vs/src/vs/ir.vs
   `vs-emit-ir-inner` names all 27 and every field read), then runs it: names resolve, literals read and arities
   index at compile time, not on every pass of a loop. Nothing is compiled to wasm and nothing is instantiated:
   the session is this instance's memory.

   Values are the runtime's own: a REPL `fn` is a real closure (compiled `map`/`reduce` call it), a literal is
   the reader's datum as the runtime's `read-string` would answer it (`vs.core/prog-h-misc-form-val`), a call
   to a runtime function goes through the vocabulary's table of function values (vs.repl.vocab).

   State: `globals` (qualified name → value) and `var-meta` (qualified name → {:doc :arglists}) are the
   instance's vars, shared by every session (Clojure's model); the per-session bindings (*ns* and the
   analyzer's NsContext, *1 *2 *3 *e) live in a session map the caller passes in `ctx`.

   Locals are the analyzer's slots: an environment is an immutable chain slot → value (a closure per binding),
   so a closure captures it by value and a recursive call never sees its caller's bindings. `recur` answers a marker the enclosing
   `fn` arity or `loop` rebinds on (the analyzer only lets it stand in tail position). A var compiles to a read
   of its CURRENT value (a redefinition is seen by every caller); `def` interns its var when it is compiled, as
   Clojure's compiler does, so a recursive fn's call to itself compiles to the var." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.interop]
            [vs.repl.vocab]))

;; ── state shared by every session ───────────────────────────────────────────────────────────────────────────

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  enter)

(def globals (atom {}))            ;; "ns/name" -> value
(def var-meta (atom {}))           ;; "ns/name" -> {:doc … :arglists …}
;; what the evaluator's own atoms change by: functions of this namespace, not `assoc` and `dissoc` read as values. Such a read takes the
;; core var's root, and that is the program's for a while in (with-redefs [assoc (fn [& _] :red)] (def x 2)), which ended in a
;; ClassCastException of the evaluator's own
(defn put [m k v] (assoc m k v))
(defn cut [m k] (dissoc m k))

(def vocab (atom {}))              ;; "name" or "ns/name" -> runtime value (vs.repl.vocab installs it)
(def vocab-arity (atom {}))        ;; "name" -> {k single-arity fn} for the names vocab still maps to vocab/fns
(def fn-cells (atom {}))           ;; "ns/name" -> the cell of the interpreted fn a def bound the var to
;; "ns/name" of the vars a def gave a root — not a def with no init, not a declare (vs.repl.session unroot-declared!):
;; defonce defines only a var with none (UP1 D1, Clojure's defonce)
(def rooted (atom #{}))
(def declared (atom #{}))          ;; "ns/name" of the vars a `declare` made
;; the interpreted calls in progress, innermost first: a chain of links (fn [] [name parent]). A call pushes its link
;; and pops it when it returns; an exception skips the pop, so the chain at the top IS the stack trace. (A `try`
;; per call would record frames as they unwind, but a try around real work costs ~40-50 us in this runtime,
;; measured — more than the rest of a call.)
(def -frames (atom nil))
(def ctx (atom nil))               ;; the session being evaluated: {:nsc … :ns "user" :*1 … :out (fn [s])}

;; `recur` writes the environment of the next pass to -recur-env and answers -recur-tag; the enclosing loop or fn
;; arity, which it always is (the analyzer only lets recur stand in tail position), rebinds and runs again. No
;; vector is made per pass (a small vector costs ~12 us in this runtime, the check is a string compare)
(def -recur-tag "\u0000vs.repl/recur")
(def -recur-env (atom nil))
(defn- recur-mark? [x] (and (string? x) (= x -recur-tag)))
(def -recur-target (atom nil))   ;; while compiling: {:slots [slot…] :rest slot-or-nil} of the enclosing loop / arity

;; a var is the symbol #'ns/name: it prints as Clojure prints a var, inside a collection too, and compares by name
(defn var-mark [qn] (symbol (str "#'" qn)))
(defn var-mark? [x]
  (and (symbol? x) (let [n (str x)] (and (> (count n) 2) (= 35 (.charCodeAt n 0)) (= 39 (.charCodeAt n 1))))))
(defn var-mark-name [x] (subs (str x) 2))

;; ── node access ─────────────────────────────────────────────────────────────────────────────────────────────

(defn kids
  "a node's children list (a form vector) as a VS vector; nil -> []"
  [v]
  (if (nil? v)
    []
    (loop [i 0 out []]
      (if (< i (count v)) (recur (inc i) (conj out (nth v i))) out))))

(declare current-ns)

(defn form-val
  "a reader datum as a runtime value (keywords from their reader block, collections from FORM blocks)"
  [f]
  ;; the runtime's *ns* (core.vs prog-h-ns-current: the " vs-load-ns" var a compiled ns form sets) is the session's
  ;; namespace first: the conversion reads ::k and ::alias/k against it (core.vs prog-h-rd-kw), as Clojure's reader
  ;; reads them against *ns*, and the form evaluated next runs there. MEASURED before (cohost boot module on the landed
  ;; pair e81074905acf6c40, 2026-12-04): after `(ns zz (:require [clojure.string :as s]))`, `(read-string "::k")`
  ;; answered :cohost.vs-boot/k and `::s/k` refused "Invalid token: ::s/k" — the program's own load namespace
  (vs.core/rt-var-set! " vs-load-ns" (current-ns))
  (vs.core/prog-h-misc-form-val f))

(defn- slot? [s] (and (number? s) (>= s 0)))
(defn- self-slot? [s] (number? s))   ;; a named fn's self slot is negative (the analyzer's fnself slot)

;; ── names ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn split-name
  "\"a.b/c\" -> [\"a.b\" \"c\"]; \"c\" -> [nil \"c\"]; \"/\" -> [nil \"/\"]"
  [nm]
  (let [n (count nm)]
    (loop [i (dec n)]
      (cond (<= i 0) [nil nm]
            (= 47 (.charCodeAt nm i)) (if (= i (dec n)) [nil nm] [(subs nm 0 i) (subs nm (inc i))])
            :else (recur (dec i))))))

(defn current-ns [] (or (:ns @ctx) "user"))

;; names the REPL defines that the analyzer's roster does not know: every namespace registers them as its own
;; defs (vs.repl.session `nsc-for`), so the analyzer answers `<ns>/in-ns`, which resolves to the REPL's function
;; the session's output settings, by the name a program reads and set!s them by (vs/repl/OUTPUT-CONTROL.md): Clojure's
;; *print-length* / *print-level* and the REPL's *output-limit* (bytes an evaluation may print). They are session
;; values like *1, and a `binding` of one holds for its form (below); the printer reads them through `knob`
;; (vs.repl.session/print-opts)
(def knobs {"*print-length*" :print-length "*print-level*" :print-level "*output-limit*" :output-limit})

;; ── per-evaluation bindings: `binding` (vs/repl/OUTPUT-CONTROL.md §7) ──────────────────────────────────────────
;; `(binding [*v* x] body)` is `(try (do (push-thread-bindings (hash-map "*v*" x)) body) (finally
;; (pop-thread-bindings)))` (macros.vs). The REPL keeps the frames of the evaluation running now, innermost last, each
;; {:knobs {setting value} :vars [[qualified-name old-value old-cell] …]}. A print setting is bound in its frame only
;; — `knob` reads the innermost binding before the session's value, so the session map is never touched; a var the
;; session defines is set while its frame stands and restored when the frame is popped, its defn cell set aside so a
;; call sees the bound value. One evaluation runs at a time in an engine, so the frames are the evaluation's:
;; vs.repl.session unwinds any left at the start and end of every input — nothing outlives it, in this session or any.
(def bind-frames (atom []))

(defn knob
  "a print setting's value now (:print-length / :print-level / :output-limit): its innermost binding, else the
   session's"
  [k]
  (let [fs @bind-frames]
    (loop [i (dec (count fs))]
      (if (< i 0)
        (get @ctx k)
        (let [kn (get (nth fs i) :knobs)]
          (if (contains? kn k) (get kn k) (recur (dec i))))))))

(defn- knob-value
  "x as the value of setting nm: nil or a non-negative integer"
  [nm x]
  (if (or (nil? x) (and (integer? x) (>= x 0)))
    x
    (throw (ex-info (str nm " must be nil or a non-negative integer, not " (pr-str x)) {:vs.repl/knob nm}))))

;; *command-line-args* (clojure.core): what clojure.main binds — nil at a REPL with no script args; a session's
;; :command-line-args when a host sets one. A namespace that reads it at load time is then requirable at the REPL.
;; *repl* (UP1 A5: clojure.core/*repl*, Clojure 1.12) is true here, as clojure.main's REPL binds it; false in a program
(def own-names ["*1" "*2" "*3" "*e" "*ns*" "in-ns" "load-file" "var-get" "*print-length*" "*print-level*"
                "*output-limit*" "*repl*" "refer" "use" "alias" "*command-line-args*"])

(def host-names
  "names a host installs over the REPL (vs.src-eval: src src! src-defs src-raw): like own-names, every namespace's
   context knows them, and they resolve to the user namespace's vars"
  (atom []))

(defn all-own-names [] (concat own-names @host-names))
;; refer / use / alias (UP1 C2) are the session's functions (vs.repl.session r-refer …): the analyzer's core roster has
;; none of them (a static unit compiles them as forms: analyzer.vs ns-op-form)
(def -own-fns #{"in-ns" "load-file" "var-get" "refer" "use" "alias"})

(declare session-var-bare lacking)
(defn- ns-now "*ns*: in a `vs -e` line the namespace itself, as its compiled program answers (`(class *ns*)` said Symbol, 2026-12-26)" []
  (let [n (symbol (current-ns))] (or (if @lacking (find-ns n)) n)))

(defn- session-var [nm]
  (let [i (loop [j (dec (count nm))] (cond (<= j 0) -1 (= 47 (.charCodeAt nm j)) j :else (recur (dec j))))
        nm (if (and (> i 0) (< i (dec (count nm)))) (subs nm (inc i)) nm)]
    (session-var-bare nm)))

(defn- session-var-bare [nm]
  (cond (= nm "*1") [true (:*1 @ctx)]
        (= nm "*2") [true (:*2 @ctx)]
        (= nm "*3") [true (:*3 @ctx)]
        (= nm "*e") [true (:*e @ctx)]
        (= nm "*ns*") [true (ns-now)]
        (= nm "*repl*") [true true]
        (= nm "*command-line-args*") [true (:command-line-args @ctx)]
        (contains? knobs nm) [true (knob (get knobs nm))]
        :else nil))

;; ── a compiled program's vars (UP1 C2: a program compiled with the REPL, vs.repl.embed) ─────────────────────────
;; The program's top-level defs, as the launcher read them from its sources: "ns/name" -> :value (a def: its value is
;; the var registry's row of that name) or :fn (a defn: a fn value minted from the name, which the link's dispatch
;; serves — vs.core/rt-var-of-fn). Only names the program defines are listed: a fn value minted for a name the link
;; does not carry traps when called (MEASURED, the BASE landing), so no name is guessed. A REPL def is written to the
;; var registry too when `mirror-defs?` is on, so the program's own code reads it there as it reads its defs.
(def program-vars (atom {}))
(def mirror-defs? (atom false))

;; ONE REGISTRY (vs-cohost unit 1): a session def is mirrored into the program's var table (mirror-def!), so the Var
;; `(var x)` answers is the program's own when the table holds it — the value compiled code takes (alter-var-root,
;; alter-meta!, var-get, a host adapter's mark-macro!); the mark stands for a name only the session holds. MEASURED
;; before (vs-cohost slice 40): stock `(. (var defn) (setMacro))` reached the compiled adapter with the mark — "cannot
;; cast string"
(defn program-var [qn]
  (let [[nsp base] (split-name qn)]
    (if (and @mirror-defs? nsp (vs.core/prog-h-ns-known? nsp))
      (let [pv (vs.core/prog-h-ns-own nsp base)] (if (or (nil? pv) (vs.core/rt-nil? pv)) nil pv))
      nil)))

(defn program-var-any
  "the program's own Var named qn whether or not the session mirrors its defs, else nil"
  [qn]
  (let [[nsp base] (split-name qn)]
    (if (and nsp (vs.core/prog-h-ns-known? nsp))
      (let [pv (vs.core/prog-h-ns-own nsp base)] (if (or (nil? pv) (vs.core/rt-nil? pv)) nil pv))
      nil)))

(declare mirror-def!)

(declare var-mark-meta reset-var-mark-meta!)

(declare cnode)

(defn- ns-key-literal? [k] (and (= "literal" (.-op k)) (= :ns (form-val (.-value k)))))

(defn meta-map-nodes
  "the map literals a def's metadata node merges (analyzer.vs vs-def: `(merge {:ns … :name …} <name meta> {:doc …}
   <defn's (merge {:arglists …} <attr-map>)> …)`; defmacro's adds {:macro true}), each as a fn of the env answering the
   map; the {:ns … :name …} one left out — its :ns calls a runtime row the evaluator does not serve (MEASURED:
   evaluating the whole node, every defn in a load-string threw `Unable to resolve symbol: vs.core/rt-ns-of`). A map
   literal reaches here as a map node, or as `(vs.core/rt-kvmap-own [k v …])` (MEASURED, scratchpad probe3/mprobe4.vs:
   a defn's {:arglists …} and its attr-map {:inline (fn [x] x) :zz 5} are that call), whose pairs are built here"
  [n]
  (let [op (.-op n)]
    (cond
      (= op "map") (if (some ns-key-literal? (kids (.-keys n))) [] [(cnode n)])
      (and (= op "call") (= "var" (.-op (.-fn n))) (= (.-name (.-fn n)) "vs.core/rt-kvmap-own")
           (= 1 (count (kids (.-args n)))) (= "vector" (.-op (nth (kids (.-args n)) 0))))
      (let [items (kids (.-items (nth (kids (.-args n)) 0)))]
        (if (and (seq items) (ns-key-literal? (nth items 0)))
          []
          (let [cs (mapv cnode items)]
            [(fn [env] (apply hash-map (map (fn [c] (c env)) cs)))])))
      (= op "call") (vec (mapcat meta-map-nodes (kids (.-args n))))
      :else [])))

(defn program-value
  "the current value of the program's def qn: a defn's fn value; a def's value through the program's own Var when its
   namespace table holds the name (a compiled def — MEASURED before (build17): cohost.shim/Symbol-intern, listed as a
   value def, read the registry row, which a compiled def never writes: \"nil cannot be called as a function\"), else
   the registry row (a var interned at run time; nil before its def has run — never a fn value minted from its name,
   which would trap when called). A def's root is read through vs.core/prog-h-var-get-forced: a root the analyzer
   deferred (a top-level slurp's text, its split-lines, a flat map) is materialised and stored back at this read, as
   Clojure's var holds it (RUNTIME UNDEFER, CP13 — forced here, at the read, instead of by core's hook sweeping every
   var on every eval: 95 ms an eval in the cohost boot program, MEASURED 2026-11-23)"
  [qn]
  (if (= :fn (get @program-vars qn))
    (vs.core/rt-var-get (vs.core/rt-var-of-fn qn))
    ;; the namespace table's Var (program-var-any) only when it holds a value: a core fn's Var there can be empty while
    ;; the registry holds the fn (lookup-key's last arm, below, has the measurement)
    (let [pv (program-var qn)]
      (if (some? pv)
        (vs.core/prog-h-var-get-forced pv)
        (let [pa (program-var-any qn) av (if (nil? pa) nil (vs.core/prog-h-var-get-forced pa))]
          (if (some? av) av (vs.core/rt-var-find qn)))))))

(defn- lookup-key
  "where a namespace-qualified name lives: [:g key] a REPL var, [:v value key] a runtime function, [:p key] a compiled
   program's var, nil"
  [qn]
  (cond (contains? @globals qn) [:g qn]
        (contains? @vocab qn) [:v (get @vocab qn) qn]
        (contains? @program-vars qn) [:p qn]
        ;; ONE REGISTRY (vs-cohost unit 1): a var the program interned at run time (clojure.core/intern, a host
        ;; adapter's intern!) lives in the var registry only; the session reads it there as a program var
        (not (vs.core/rt-nil? (vs.core/rt-var-find qn))) [:p qn]
        ;; a compiled def the registry does not hold: the program namespace table's own Var, which find-var reads (the
        ;; P1 record expansion's ->T / map->T defns). MEASURED before (cohost boot, 2026-12-04, pair e81074905acf6c40):
        ;; `(cohost.adapter/->SB 1)` refused "Unable to resolve symbol: cohost.adapter/->SB" while `(find-var
        ;; (quote cohost.adapter/->SB))` answered #'cohost.adapter/->SB
        ;; only a Var that holds a value: clojure.core's Vars sit in the table empty, and claiming one here hid the
        ;; core-name fallback (resolve-key). MEASURED (probe over session.vs, 2026-12-04, pair 40da2138f0218288):
        ;; `clojure.core/hash-map` answered nil, so every `binding` (its expansion's hash-map) and every map destructure
        ;; failed "nil cannot be called as a function" — session_test 4 assertions
        (let [pa (program-var-any qn)] (and (some? pa) (some? (vs.core/prog-h-var-get-forced pa)))) [:p qn]
        :else nil))

(defn resolve-key
  "where a symbol's name as the analyzer left it lives (lookup-key's answer), the session vars aside"
  [nm]
  (let [[nsp base] (split-name nm)]
    (if nsp
      (or (lookup-key (str nsp "/" base))
          (if (or (= nsp "clojure.core") (= nsp "vs.core") (contains? -own-fns base)) (lookup-key base) nil)
          ;; a host-installed name (host-names) is the user namespace's var, from every namespace
          (if (some (fn [h] (= h base)) @host-names) (lookup-key (str "user/" base)) nil))
      (or (lookup-key (str (current-ns) "/" nm))
          (lookup-key nm)
          (lookup-key (str "user/" nm))))))

(defn resolve-name
  "[found? value] for a symbol's name as the analyzer left it"
  [nm]
  (or (session-var nm)
      (let [r (resolve-key nm)]
        (cond (nil? r) nil
              (= :g (nth r 0)) [true (get @globals (nth r 1))]
              (= :p (nth r 0)) [true (program-value (nth r 1))]
              :else [true (nth r 1)]))))

;; WHAT THIS EVALUATOR HAS NOT GOT IS NO PROGRAM'S TO CATCH (2026-12-25). A runtime name the vocabulary misses; a host class it
;; does not carry (src/java), with its constructors, statics, methods and threads; a kind of form it does not evaluate: a
;; compiled program has them, so the lack is this evaluator's and never a condition of the program's. It was thrown as the
;; program's own exceptions are. MEASURED on the released evaluator: `(try (Integer/parseInt "12") (catch Exception e 0))`
;; answered 0 and `(try (.trim " a ") (catch Exception e :wrong))` :wrong, exit 0 — wrong answers, silently. Every one of them
;; now goes through `lack!`, and
;;   - no catch of the program sees it (c-try), not in a cause chain nor thrown again by a delay that kept it; a finally still
;;     runs, for what it puts back, and cannot replace it;
;;   - whatever else swallowed it — an agent, a test runner, compiled code of the runtime's — the form the person typed ends
;;     with it (vs.repl.session eval-form reads `lacked`);
;;   - a `vs -e` line's runner (vs.repl.line) sets `lacking`, a fn of a kind and the thing. It is called with a :lack at once,
;;     where the lack is met, and before the line runs with every :name that has no value yet, every :class and :method the
;;     line spells, every kind of form not evaluated here (:op): the line can then go to a route that has them.
;; Where the two cannot be told apart — the evaluator lacks it, the program is wrong — it is a lack.
;; NOT SO ONCE A `vs -e` LINE HAS EVALUATED A TEXT OF ITS OWN (`asked`: eval, load-string, load-file). A compiled program has no
;; evaluator and throws there, so no other route has the answer: what is missing from then on throws at once, as an exception of
;; the program's, which its catch may take. MEASURED (2026-12-26): `(try (eval '(fold + [1 2])) (catch Throwable e (ex-message
;; e)))` was handed on, and compiled it said "eval needs the REPL" after minutes; `(try (eval '(nosuch/f 1)) (catch Throwable e
;; :threw))` ended in an error, Clojure and the release before said :threw
(def lacking (atom nil))
(def asked (atom false))
(def ^:private lacked (atom nil))   ;; the first lack met since the outermost form began
(def ^:private depth (atom 0))      ;; forms being evaluated, one within another (load-string, require)

(defn- meet! [kind what] (when-not @asked (when-let [h @lacking] (h kind what))) nil)

(defn lack! [msg data]
  (when @asked (throw (ex-info msg data)))
  (meet! :lack (or (:vs.repl/unresolved data) (:vs.repl/ns data) msg))
  (let [e (ex-info msg (assoc data :vs.repl/lack true))]
    (when (nil? @lacked) (reset! lacked e))
    (throw e)))

(defn- lack? [e]
  (loop [x e i 0]
    (if (or (nil? x) (> i 9))
      false
      (let [d (ex-data x)] (if (and (map? d) (contains? d :vs.repl/lack)) true (recur (ex-cause x) (inc i)))))))

(defn reset-lacked! "a person's evaluation begins" [] (reset! depth 0) (reset! lacked nil) nil)
(defn enter-form! [] (when (= 0 @depth) (reset! lacked nil)) (swap! depth inc) nil)
(defn leave-form! "-> the lack the form met, or nil" [] (swap! depth dec) @lacked)

;; A NAME UNDER AN ALIAS NOTHING MADE is the program's mistake, and Clojure's compiler refuses it: no catch of the program sees
;; it. The analyzer leaves a throw where the form runs (analyzer.vs ns-op-throw), which one could. MEASURED (2026-12-25): `(try (do
;; (require '[clojure.string :as s]) (s/trim " a ")) (catch Throwable e :threw))` answered :threw. It ends the form as a lack
;; does, but is nobody else's to answer: the line is not handed on (vs.repl.line threw!)
(defn refuse! [msg]
  (when @asked (throw (vs.core/prog-h-throwable "java.lang.RuntimeException" msg)))
  (let [e (ex-info msg {:vs.repl/lack true :vs.repl/refused true})]
    (when (nil? @lacked) (reset! lacked e))
    (throw e)))

(declare literal-text)

(defn- unknown-alias
  "the message of the throw the analyzer writes for such a name, or nil: (vs.core/prog-h-throwable \"…RuntimeException\" \"No such
   namespace: s\")"
  [n]
  (when (and n (= "call" (.-op n)) (= "var" (.-op (.-fn n))) (= "vs.core/prog-h-throwable" (.-name (.-fn n))))
    (let [as (kids (.-args n)) m (if (= 2 (count as)) (literal-text (nth as 1)) nil)]
      (if (and m (str/starts-with? m "No such namespace: ")) m nil))))

(defn resolve-var [nm]
  (let [r (resolve-name nm)]
    (if r
      (nth r 1)
      (lack! (str "Unable to resolve symbol: " nm " in this context") {:vs.repl/unresolved nm}))))

;; ── the host classes (src/java) this evaluator may not carry ────────────────────────────────────────────────

(def read-source (atom nil))             ;; a path's text or nil (vs.repl.session install!)
(def ^:private class-texts (atom {}))    ;; class -> its source's text in the tree, "" when the tree has none, nil: no tree

(defn- class-text [c]
  (let [t (get @class-texts c :none)]
    (if (not= t :none)
      t
      (let [root (System/getenv "VSROOT") rd @read-source
            t (if (or (nil? rd) (nil? root) (= "" root))
                nil
                (let [x (rd (str root "/src/" (str/replace c "." "/") ".vs"))] (if (string? x) x "")))]
        (swap! class-texts put c t)
        t))))

(def ^:private carried (atom #{}))       ;; the host classes this evaluator has (vs.repl.classes)

(defn carry!
  "once, when the evaluator is made, after its vocabulary: it has these host classes, and their statics by name"
  [classes statics]
  (reset! carried classes)
  (swap! vocab merge statics)
  nil)

(defn absent-class?
  "whether a program compiled from this tree would carry host class `c` and this evaluator does not"
  [c]
  (and (not (contains? @carried c))
       (nil? (find-ns (symbol c)))
       (let [t (class-text c)] (if (nil? t) (str/starts-with? c "java.") (not= t "")))))

(defn- absent-method?
  "whether a class of x's that this evaluator does not carry has a method m: its source names it, `\"trim\" (fn …`. Of a
   string's methods served here (c-interop) none is absent: called with another number of arguments, `(.substring \"abc\")`, it
   is the program's mistake, and the IllegalArgumentException stands"
  [x m]
  (let [q (str "\"" m "\"")]
    (and (not (and (string? x) (contains? vs.repl.vocab/served-methods m)))
         (boolean (some (fn [c] (and (absent-class? c) (let [t (class-text c)] (or (nil? t) (str/includes? t q)))))
                        (vs.interop/linearize (vs.interop/class-name-of x)))))))

(defn invoke-method
  "`(.m x arg…)` past the served methods: vs.interop's, but a method only an absent class has is a lack, not the
   IllegalArgumentException of a receiver that has none"
  [x m args]
  (try (vs.interop/invoke* x m args)
       (catch :default e
         (if (and (some? x) (= "java.lang.IllegalArgumentException" (get e :vs-type))
                  (str/starts-with? (str (ex-message e)) "No matching ") (absent-method? x m))
           (lack! (str (ex-message e) ", which this evaluator does not carry") {:vs.repl/unresolved m})
           (throw e)))))

(defn construct
  "`(C. arg…)`: a class with no constructor here is a lack (a throwable needs none: vs.interop construct*)"
  [c args]
  (if (and (nil? (get (vs.interop/class-info c) :ctor)) (not (vs.interop/subclass? "java.lang.Throwable" c)))
    (lack! (str "Unable to resolve class: " c " in this context") {:vs.repl/unresolved c})
    (vs.interop/construct* c args)))

(defn- literal-text [n] (let [v (if (and n (= "literal" (.-op n))) (form-val (.-value n)) nil)] (if (string? v) v nil)))

;; HOW MANY ARGUMENTS THESE TAKE HERE. The vocabulary's functions take the rest of their arguments through `apply` of the runtime's
;; function, and compiled code refuses these of six or seven arguments that way, where it answers the call itself: so a call with more
;; is the compiler's, before the line starts. MEASURED before (2026-12-26): `(sorted-set-by > 1 2 3 4 5 6)`, `(agent 1 :meta {:a 1}
;; :validator number? :error-mode :continue)` and `(extend String P m Q n R o)` ended in "Wrong number of args (7) passed to a fn". A
;; function given on as a value, `(apply sorted-set-by > [1 2 3 4 5 6])`, ends so in a compiled program too, and does here
(def ^:private takes "test/hosts/native/e_line_answers.vs asks a call of each with one more"
  {"agent" 6 "aget" 6 "aset" 7 "atom" 6 "await" 5 "await-for" 6 "extend" 6 "make-array" 6 "ref" 6 "send" 6 "send-off" 6 "send-via" 6
   "sequence" 6 "sorted-map-by" 6 "sorted-set-by" 6})

(defn- meet-call!
  "the host class or method a call the analyzer wrote names: (vs.interop/construct \"C\" …), (vs.interop/invoke x \"m\" …), a class
   value (vs.core/prog-h-type-object \"java.util/UUID\"), a catch's (vs.core/prog-h-catch? \"C\" e); or a call with more arguments
   than the function takes here"
  [n]
  (when (= "var" (.-op (.-fn n)))
    (let [f (.-name (.-fn n)) as (kids (.-args n)) at (fn [i] (if (< i (count as)) (literal-text (nth as i)) nil))]
      (cond
        (= f "vs.interop/invoke") (when-let [m (at 1)] (meet! :method m))
        (= f "vs.interop/construct") (when-let [c (at 0)] (meet! :class c))
        (= f "vs.core/prog-h-catch?") (when-let [c (at 0)] (meet! :class c))
        (= f "vs.core/prog-h-type-object") (when-let [c (at 0)] (meet! :class (str/replace c "/" ".")))
        :else (let [t (get takes f)]
                (when (and (some? t) (> (count as) t) (= :v (nth (or (resolve-key f) [nil]) 0)))
                  (meet! :op (str f " of " (count as) " arguments"))))))))

;; ── invocation ──────────────────────────────────────────────────────────────────────────────────────────────

(defn- typed? "an instance of a defrecord or a deftype" [f] (or (record? f) (vs.core/prog-h-jdt? f)))

(defn invoke
  "calls f with args (a vector) the way Clojure would: a fn, a keyword, a symbol, a map, a set, a vector, a var, and an instance
   whose type implements clojure.lang.IFn, by its own `invoke` (any other instance: the ClassCastException). MEASURED before
   (2026-12-26), where Clojure and the compiled call answer 5, 5 and 1: `(deftype T [a] clojure.lang.IFn (invoke [_ x] (+ a x)))
   ((T. 4) 1)` was a ClassCastException, the same of a defrecord printed nothing, `('a {'a 1})` was a ClassCastException"
  [f args]
  (cond
    (fn? f) (apply f args)
    (var-mark? f) (invoke (resolve-var (var-mark-name f)) args)
    (or (keyword? f) (symbol? f)) (if (= 2 (count args)) (get (nth args 0) f (nth args 1)) (get (nth args 0) f))
    (vs.core/prog-h-unbound? f) (vs.interop/throw! "java.lang.IllegalStateException" (str "Attempting to call unbound fn: " (:var f)))
    (and (map? f) (not (typed? f))) (if (= 2 (count args)) (get f (nth args 0) (nth args 1)) (get f (nth args 0)))
    (set? f) (get f (nth args 0))
    (vector? f) (nth f (nth args 0))
    (typed? f) (vs.interop/-jinvoke f args)
    (var? f) (invoke (deref f) args)     ;; a var of the runtime's own: (#'inc 1), ((resolve 'inc) 1)
    ;; Clojure's classes, as the compiled call raises them (MEASURED before, 2026-12-25: `(try (1 2) (catch ClassCastException e …))`
    ;; was not caught — an ExceptionInfo); a `vs -e` line has the compiled call's words too
    (nil? f) (vs.interop/throw! "java.lang.NullPointerException" (if @lacking nil "nil cannot be called as a function"))
    ;; what is known to be no function; anything else may be one this evaluator does not know, and a line with it is handed on
    ;; (`(#'inc 1)` was, before the arm for a var: a ClassCastException at once, 2 from the compiler). MEASURED 2026-12-26
    :else (do (when-not (or (string? f) (number? f) (boolean? f) (char? f) (seq? f) (vs.core/rt-regex? f) (vs.core/-atom? f) (volatile? f) (delay? f))
                (meet! :op (str "a call of class " (vs.interop/class-name-of f))))
              (vs.interop/throw! "java.lang.ClassCastException"
                                 (if @lacking (str f) (str (pr-str f) " cannot be called as a function"))))))

;; ── compiling: every analyzer node becomes a closure (fn [env] value), once ─────────────────────────────────
;; An input is compiled when it is evaluated, then run: names resolve, literals read, children are listed and
;; arities indexed ONCE, not on every evaluation of a loop body or a call.
;;
;; The environment is a chain of closures, (env slot) -> value: binding a slot is one closure over the previous
;; env. Measured in this runtime: two such extensions cost ~0.4 us where two `assoc`s on a 10-entry map cost ~37
;; us; a lookup 10 links deep ~1.2 us, a map `get` ~1.3 us. A closure captures the chain it was made in (by value:
;; nothing in a chain ever changes). A loop or fn arity keeps its BASE env under a reserved key, so `recur` rebuilds
;; the next pass from the base instead of growing the chain.

(declare cnode)

(defn root-env "the empty environment" [s] nil)
(defn- env+ [env slot v] (fn [s] (if (= s slot) v (env s))))
(def -key-seq (atom 0))
(defn- fresh-key "a reserved env key (analyzer slots are small; these are far below)" []
  (- -1000000 (swap! -key-seq inc)))

(defn- cnodes [v] (mapv cnode (kids v)))

(defn- run-all [cs env]
  (let [k (count cs)]
    (loop [i 0 out []] (if (< i k) (recur (inc i) (conj out ((nth cs i) env))) out))))

(defn- bind-all
  "binds [slot compiled-init] pairs in order, each init seeing the ones before"
  [bs env]
  (let [k (count bs)]
    (loop [i 0 e env]
      (if (< i k) (let [b (nth bs i)] (recur (inc i) (env+ e (nth b 0) ((nth b 1) e)))) e))))

(defn- c-bindings [v] (mapv (fn [b] [(.-slot b) (cnode (.-init b))]) (kids v)))

(defn- with-recur-target
  "compiles node n with t as the recur target of the recurs inside it (not inside a nested fn: its arities set
   their own)"
  [t n]
  (let [saved @-recur-target]
    (reset! -recur-target t)
    (try (cnode n) (finally (reset! -recur-target saved)))))

(defn- bind-vals [env slots vals]
  (let [k (count slots)]
    (loop [i 0 e env] (if (< i k) (recur (inc i) (env+ e (nth slots i) (nth vals i))) e))))

(defn- c-recur [n]
  (let [as (cnodes (.-args n))
        t @-recur-target
        slots (:slots t)
        rst (:rest t)
        key (:key t)
        k (count as)
        ;; the next pass's env: the target's base env (with its key again) and the new bindings
        base (fn [env] (let [b (env key)] (env+ b key b)))]
    (cond
      ;; into a variadic arity: the fixed params, then the rest as ONE seq (Clojure's rule)
      (some? rst) (fn [env] (let [vals (run-all as env)]
                              (reset! -recur-env (env+ (bind-vals (base env) slots vals) rst (nth vals (count slots))))
                              -recur-tag))
      (= k 0) (fn [env] (reset! -recur-env (base env)) -recur-tag)
      (= k 1) (let [a0 (nth as 0) s0 (nth slots 0)]
                (fn [env] (let [x (a0 env)] (reset! -recur-env (env+ (base env) s0 x)) -recur-tag)))
      (= k 2) (let [a0 (nth as 0) a1 (nth as 1) s0 (nth slots 0) s1 (nth slots 1)]
                (fn [env] (let [x (a0 env) y (a1 env)] (reset! -recur-env (env+ (env+ (base env) s0 x) s1 y)) -recur-tag)))
      :else (fn [env] (let [vals (run-all as env)] (reset! -recur-env (bind-vals (base env) slots vals)) -recur-tag)))))

(defn- static-fn
  "the single-arity wrapper a call of k arguments to a runtime function compiles to, when the callee is one"
  [fnode k]
  (if (and (= "var" (.-op fnode)) (<= k 3) (not (session-var (.-name fnode))))
    (let [r (resolve-key (.-name fnode))]
      (if (and r (= :v (nth r 0))) (get (get @vocab-arity (nth r 2)) k) nil))
    nil))

(defn- var-key
  "the globals key a call's callee var resolves to now, or nil"
  [fnode]
  (if (and (= "var" (.-op fnode)) (not (session-var (.-name fnode))))
    (let [r (resolve-key (.-name fnode))] (if (and r (= :g (nth r 0))) (nth r 1) nil))
    nil))

;; ── the analyzer's var rows (UP1 A5: a var is a runtime value) ──────────────────────────────────────────────
;; The analyzer lowers `(var x)` / #'x to (vs.core/rt-var-of "<name>") — rt-var-of-fn for a defn's var, rt-var-of-root
;; for a core dynamic var's — a read of a core dynamic var no namespace here defines to (vs.core/rt-dyn "<name>" root)
;; and a read of *ns* to (vs.core/rt-ns-cur "<ns>"): rows of a compiled program's runtime. The REPL's vars are its own
;; (var-mark, globals, the settings), so a call of one compiles to the REPL's value: the var-mark a var-ref node made
;; (a name only the runtime's vocabulary holds, under clojure.core), the setting's value or the root, the session's
;; *ns*. MEASURED before: `@#'vx` / `(#'vsq 4)` stopped with `Unable to resolve symbol: vs.core/rt-var-of`
(def -var-rows #{"vs.core/rt-var-of" "vs.core/rt-var-of-fn" "vs.core/rt-var-of-root"})

;; read when the call runs, so a def earlier in the same input counts; a name of this namespace nothing defines is
;; named bare, as the form spelled it — `(binding [no-such-var 1] …)` refuses "Unable to resolve var: no-such-var",
;; Clojure's message (the analyzer qualifies it `user/no-such-var`)
(defn- var-row-mark [nm]
  (let [[nsp b] (split-name nm)
        own (str (current-ns) "/" nm)]
    (var-mark (cond (contains? @globals nm) nm
                    nsp (if (= nsp (current-ns)) b nm)
                    (contains? @globals own) own
                    (contains? @vocab nm) (str "clojure.core/" nm)
                    :else nm))))

;; THE PROGRAM'S OWN VAR (type-system unit 4, docs/type-system/U4-capabilities.md §3.1): `(var x)` of a name the compiled
;; program holds and the session does not is the runtime's own Var — the row the analyzer lowered (var x) to, rt-var-of or
;; rt-var-of-fn: the registry's Var by name, the one the program's compiled #'x answers and the namespace table holds
;; (core.vs prog-h-var-intern: rt-var-named) — whether or not the session mirrors defs. A store from eval
;; (alter-var-root, with-redefs) then moves the var the program reads, as Clojure's one var does. MEASURED before (pair
;; 95a011ef, docs/receipts/2026-12-12-eval-alter-var-root): in a REPL-mode file, eval's (var ns/f) of the file's defn
;; answered the mark #'f — program-var reads the table only when the session mirrors defs, and a name of the current
;; namespace is marked bare — so alter-var-root stored into globals under "f", and a deref in the same eval form and the
;; file's own @#'f both read the old root. A session var, a vocabulary name and a core dynamic var keep their marks.
(defn- program-row-var [row mn]
  (let [qn (if (nil? (nth (split-name mn) 0)) (str (current-ns) "/" mn) mn)
        r (lookup-key qn)]
    (cond (not (and r (= :p (nth r 0)))) nil
          (= row "vs.core/rt-var-of-fn") (vs.core/rt-var-of-fn qn)
          (= row "vs.core/rt-var-of") (vs.core/rt-var-of qn)
          :else nil)))

(defn- var-row-value [row nm]
  (let [mark (var-row-mark nm)
        mn (var-mark-name mark)
        pv (program-var mn)]
    ;; a `vs -e` line's settings (*print-length*, *1 …) keep their marks: `(set! *print-length* 2)` is a var-set of the mark
    (cond (and @lacking (session-var mn)) mark
          (some? pv) pv
          :else (let [rv (program-row-var row mn)] (if (nil? rv) mark rv)))))

(defn as-mark
  "in a `vs -e` line, whose defs are the program's too (`mirror-defs?`): the REPL's mark of a var the line defined, for the verbs that
   write it, so that its value, its defn cell and the program's Var stay one; anything else as it is"
  [x]
  (if (and @lacking (var? x)) (let [qn (subs (str x) 2)] (if (contains? @globals qn) (var-mark qn) x)) x))

;; the def rows' argument is the def's own var: its MARK, whatever `(var x)` answers compiled code (the rows read the
;; session's tables by the mark's name)
(defn- c-var-row-mark [a0]
  (let [f (.-fn a0)
        as (kids (.-args a0))
        a (if (> (count as) 0) (nth as 0) nil)
        nm (if (and a (= "literal" (.-op a))) (form-val (.-value a)) nil)]
    (if (and (= "call" (.-op a0)) (= "var" (.-op f)) (contains? -var-rows (.-name f)) (string? nm))
      (fn [_] (var-row-mark nm))
      (cnode a0))))

;; the def's own answer (prog-h-def-var!, prog-h-def-meta!: `(do <def> (prog-h-def-var! (var name)))`): the program's
;; Var when its table holds the name — stock defonce reads `(.hasRoot (def name))` of it — else the mark. MEASURED
;; before (build17): `(.hasRoot (def hr2 1))` reached the shim with the mark, "No matching field found: hasRoot for
;; class clojure.lang.Symbol"
(defn- c-var-row-var [a0]
  (let [f (.-fn a0)
        as (kids (.-args a0))
        a (if (> (count as) 0) (nth as 0) nil)
        nm (if (and a (= "literal" (.-op a))) (form-val (.-value a)) nil)]
    (if (and (= "call" (.-op a0)) (= "var" (.-op f)) (contains? -var-rows (.-name f)) (string? nm))
      (let [row (.-name f)] (fn [_] (var-row-value row nm)))
      (cnode a0))))

(defn- c-var-row
  "the closure a call of one of the analyzer's var rows compiles to, or nil when n calls none"
  [n]
  (let [f (.-fn n)
        as (kids (.-args n))
        a0 (if (> (count as) 0) (nth as 0) nil)
        nm (if (and a0 (= "literal" (.-op a0))) (form-val (.-value a0)) nil)]
    (cond
      ;; a def's var metadata (analyzer.vs vs-def, UP1 A5) — the REPL keeps a var's doc and arglists itself
      ;; (vs.repl.session): the var the def answers
      ;; — and a :macro in that metadata reaches the program's Var, the one the analyzer asks whether a head is a macro
      ;; (analyzer.vs mx-var-of / mx-var-flag?: Clojure's Var.isMacro), the def mirrored there first when the session
      ;; does not mirror its defs. MEASURED before (up1_compiler_macro_test; JVM Clojure 1.12.0 answers 7, :defined,
      ;; [true true]): a REPL defmacro's Var had no :macro, so its next use compiled as a fn call — `Wrong number of args
      ;; (0) passed to: up1-compiler-macro-test/cemit1`, and `Unable to resolve symbol: x` for a macro's unevaluated arg
      ;; The metadata is the node's map literals evaluated and merged (meta-map-nodes; a map that throws is left out), on
      ;; the program's Var when there is one, else on the REPL's mark (reset-var-mark-meta!) — Clojure's def gives the
      ;; var the attr-map, so `(:inline (meta (var f)))` reads its :inline (c0292, JVM: 7; MEASURED before: nil)
      (and (= "var" (.-op f)) (= (.-name f) "vs.core/prog-h-def-meta!") a0)
      (let [c (c-var-row-var a0)
            ms (if (> (count as) 1) (meta-map-nodes (nth as 1)) [])]
        (if (empty? ms)
          c
          (fn [env]
            (let [v (c env)
                  m (reduce (fn [acc mc] (let [r (vs.core/rt-try-any (fn [] (mc env)))] (if (map? r) (merge acc r) acc)))
                            {} ms)
                  qn (if (var-mark? v) (var-mark-name v) nil)
                  _ (when (and qn (get m :macro)) (mirror-def! qn (get @globals qn)))
                  pv (if qn (program-var-any qn) v)]
              (cond
                ;; the def's metadata over the var's (its :macro only as this def says), and a :dynamic def's var made
                ;; bindable — what vs.core/prog-h-def-meta! does for a compiled def (flags bit 8, the kernel's bcheck)
                (and pv (not (var-mark? pv)))
                (do (vs.core/rt-var-meta! pv (merge (dissoc (or (meta pv) {}) :macro) m))
                    (when (get m :dynamic) (vs.core/rt-var-dynamic! pv)))
                qn (reset-var-mark-meta! v (merge (dissoc (var-mark-meta v) :macro) m)))
              (if qn (or pv v) v)))))
      ;; a def with no metadata of its own is `(do <def> (vs.core/prog-h-def-var! (var name)))` (analyzer.vs vs-def, UP1
      ;; D1: the runtime's row interns the var in its namespace and runs its watches); the REPL's vars are its own — the
      ;; argument is a var-mark, not a runtime var — so, as for prog-h-def-meta!, the def answers its var. MEASURED
      ;; before (the D1 builder, bake 4): `(def v 5)` answered `Unable to resolve symbol: vs.core/prog-h-def-var!`
      ;; (vs/repl/test/session_test.vs, nrepl_ops_test.vs)
      (and (= "var" (.-op f)) (= (.-name f) "vs.core/prog-h-def-var!") a0) (c-var-row-var a0)
      ;; a def with no init that no declare made has the init `(vs.core/prog-h-def-unbound (var name))` (UP1 D1: a var
      ;; with no root is Clojure's Var$Unbound, one with a root keeps it): the REPL var keeps the value it has, as
      ;; Clojure's def keeps a root — nil for a new one (c-def interns it nil), the REPL's unbound value before D1
      ;; — and `(vs.core/rt-var-root (var name))` the one a declare made (analyzer.vs vs-def, A5), which reads the same: what
      ;; the var holds, else nil. MEASURED before (2026-12-25): `(do (declare zz) (def zz 1) zz)` answered `Unable to resolve
      ;; symbol: vs.core/rt-var-root`, and the kernel's row handed the REPL's mark read past the memory's end
      (and (= "var" (.-op f)) (or (= (.-name f) "vs.core/prog-h-def-unbound") (= (.-name f) "vs.core/rt-var-root")) a0)
      (let [c (c-var-row-mark a0)] (fn [env] (get @globals (var-mark-name (c env)))))
      ;; (defonce name expr) is (def name (vs.core/prog-h-defonce (var name) (fn [] expr))) (macros.vs, UP1 D1): expr runs
      ;; only when no def gave the var a root (`rooted`), else the var keeps its value — Clojure's defonce. MEASURED
      ;; before (bake 4): `(defonce po 1)` answered `Unable to resolve symbol: vs.core/prog-h-defonce` (BASE's defonce was
      ;; a plain def, which re-defined every time)
      (and (= "var" (.-op f)) (= (.-name f) "vs.core/prog-h-defonce") a0 (> (count as) 1))
      (let [c (c-var-row-mark a0) th (cnode (nth as 1))]
        (fn [env] (let [qn (var-mark-name (c env))]
                    (if (contains? @rooted qn) (get @globals qn) (invoke (th env) [])))))
      ;; (defmulti name …) is (def name (vs.core/prog-h-defmulti (var name) "name" dispatch default hierarchy)), with a sixth
      ;; argument when the dispatch form reads one keyword (prog-h-defmulti-kwr: macros.vs -mm-reader-kw). The row asks the
      ;; runtime's var whether it holds a multimethod already, and keeps that one (Clojure's defmulti is a defonce); the
      ;; REPL's var is a mark, so its table is asked here and the row is given a var no def has reached. MEASURED before
      ;; (2026-12-25): `(do (defmulti area :shape) …)` answered `Unable to resolve symbol: vs.core/prog-h-defmulti-kwr`, and
      ;; the row handed the mark read past the memory's end
      (and (= "var" (.-op f)) (or (= (.-name f) "vs.core/prog-h-defmulti") (= (.-name f) "vs.core/prog-h-defmulti-kwr")) a0 (> (count as) 4))
      (let [c (c-var-row-mark a0) cs (cnodes (rest as))]
        (fn [env]
          (let [held (get @globals (var-mark-name (c env)))]
            (if (vs.core/rt-mfn? held)
              held
              (let [xs (run-all cs env) v (vs.core/rt-var-of "vs.repl/a-new-multimethod")]
                (if (> (count xs) 4)
                  (vs.core/prog-h-defmulti-kwr v (nth xs 0) (nth xs 1) (nth xs 2) (nth xs 3) (nth xs 4))
                  (vs.core/prog-h-defmulti v (nth xs 0) (nth xs 1) (nth xs 2) (nth xs 3))))))))
      ;; the analyzer's last-use drop (analyzer.vs L21 A1 / C2: `(vs.core/rt-drop-own x)` once a fresh value's reads are
      ;; done) frees what x holds. The evaluator's values are not the compiled code's: a literal node answers the one
      ;; value it captured (the "literal" arm of cnode), so a dropped "fresh" value may be one the session still holds.
      ;; Here the drop evaluates x and frees nothing (the tally reclaims it); the answer is nil. MEASURED before (cohost
      ;; boot, 2026-12-04): cohost.boot/boot! stopped with "Unable to resolve symbol: vs.core/rt-drop-own in this context"
      (and (= "var" (.-op f)) (= (.-name f) "vs.core/rt-drop-own") a0)
      (let [c (cnode a0)] (fn [env] (c env) nil))
      (not (and (= "var" (.-op f)) (string? nm))) nil
      (contains? -var-rows (.-name f)) (let [row (.-name f)] (fn [_] (var-row-value row nm)))
      ;; a class token's value — `String`, `java.util.Date`, a deftype's `T` — is (vs.core/prog-h-type-object "<qname>")
      ;; (analyzer.vs class-value-node, L11 C13): the ONE Class object the runtime holds for the name, so (identical?
      ;; String String) and (instance? String "a") answer as compiled. The REPL calls the runtime's own row, as
      ;; vs.interop/class-for does — the name is no vocabulary entry and no program def, and the resolver has nothing
      ;; else to find it by. MEASURED before (2026-10-25, hi_repl_methods_test hi-c6-type-and-class-repl):
      ;; `(instance? String "a")` threw "Unable to resolve symbol: vs.core/prog-h-type-object in this context"
      (= (.-name f) "vs.core/prog-h-type-object") (fn [_] (vs.core/prog-h-type-object nm))
      ;; the binding in force, else the root. MEASURED before (2026-12-26): the root always, so `(binding [*out* w] *out*)` answered
      ;; System/out and `(str *out*)` in it "#object[]", where a compiled program answers w and its text
      (= (.-name f) "vs.core/rt-dyn") (if (contains? knobs nm)
                                        (let [k (get knobs nm)] (fn [_] (knob k)))
                                        (let [root (cnode (nth as 1))] (fn [env] (vs.core/rt-dyn nm (root env)))))
      (= (.-name f) "vs.core/rt-ns-cur") (fn [_] (ns-now))
      :else nil)))

(defn- c-call-plain [n]
  (let [as (cnodes (.-args n)) k (count as)
        sf (static-fn (.-fn n) k)
        f (if sf nil (cnode (.-fn n)))
        vk (if sf nil (var-key (.-fn n)))]
    (cond
      ;; the callee is a var: when a def bound it to an interpreted fn, enter its cell (no fn-value dispatch)
      (and vk (= k 0)) (fn [env] (let [c (get @fn-cells vk)] (if c (enter c 0 nil nil nil) (let [fv (f env)] (if (fn? fv) (fv) (invoke fv []))))))
      (and vk (= k 1)) (let [a0 (nth as 0)]
                         (fn [env] (let [c (get @fn-cells vk)]
                                     (if c (enter c 1 (a0 env) nil nil)
                                         (let [fv (f env) x (a0 env)] (if (fn? fv) (fv x) (invoke fv [x])))))))
      (and vk (= k 2)) (let [a0 (nth as 0) a1 (nth as 1)]
                         (fn [env] (let [c (get @fn-cells vk)]
                                     (if c (enter c 2 (a0 env) (a1 env) nil)
                                         (let [fv (f env) x (a0 env) y (a1 env)] (if (fn? fv) (fv x y) (invoke fv [x y])))))))
      (and vk (= k 3)) (let [a0 (nth as 0) a1 (nth as 1) a2 (nth as 2)]
                         (fn [env] (let [c (get @fn-cells vk)]
                                     (if c (enter c 3 (a0 env) (a1 env) (a2 env))
                                         (let [fv (f env) x (a0 env) y (a1 env) z (a2 env)]
                                           (if (fn? fv) (fv x y z) (invoke fv [x y z])))))))
      (and sf (= k 0)) (fn [_] (sf))
      (and sf (= k 1)) (let [a0 (nth as 0)] (fn [env] (sf (a0 env))))
      (and sf (= k 2)) (let [a0 (nth as 0) a1 (nth as 1)] (fn [env] (sf (a0 env) (a1 env))))
      (and sf (= k 3)) (let [a0 (nth as 0) a1 (nth as 1) a2 (nth as 2)] (fn [env] (sf (a0 env) (a1 env) (a2 env))))
      (= k 0) (fn [env] (let [fv (f env)] (if (fn? fv) (fv) (invoke fv []))))
      (= k 1) (let [a0 (nth as 0)]
                (fn [env] (let [fv (f env) x (a0 env)] (if (fn? fv) (fv x) (invoke fv [x])))))
      (= k 2) (let [a0 (nth as 0) a1 (nth as 1)]
                (fn [env] (let [fv (f env) x (a0 env) y (a1 env)] (if (fn? fv) (fv x y) (invoke fv [x y])))))
      (= k 3) (let [a0 (nth as 0) a1 (nth as 1) a2 (nth as 2)]
                (fn [env] (let [fv (f env) x (a0 env) y (a1 env) z (a2 env)]
                            (if (fn? fv) (fv x y z) (invoke fv [x y z])))))
      :else (fn [env] (let [fv (f env)] (invoke fv (run-all as env)))))))

(defn- c-call [n]
  (when @lacking (meet-call! n))
  (or (c-var-row n) (c-call-plain n)))

(defn- as-read
  "x, the root of the declared var named qn, as a name reads it. In a `vs -e` line the root of a name that a `declare` made and no def yet is a
   function that throws Clojure's error when it is called, by the line or by a function it is given to, as in a compiled program.
   MEASURED before (2026-12-26): it was the runtime's Unbound value, a map, so `(declare f) (f 1)`, `(map f [1])` and `(apply f [1])`
   answered nil, (nil) and nil. The name of a `(def x)` stays that map, as a compiled program reads it"
  [qn x]
  (if (vs.core/prog-h-unbound? x)
    (fn [& _] (vs.interop/throw! "java.lang.IllegalStateException" (str "Attempting to call unbound fn: #'" qn)))
    x))

(defn- c-var [n]
  (let [nm (.-name n)]
    (if (session-var nm)
      (fn [_] (nth (session-var nm) 1))
      (let [r (resolve-key nm)]
        (cond
          (nil? r) (do (meet! :name nm) (fn [_] (resolve-var nm)))   ;; not defined yet: resolved when it runs
          ;; a var: its CURRENT value — the registry row's when the def is mirrored there (an alter-var-root through
          ;; the program's Var lands in the row; the session's own map would read stale), else the session's
          ;; the registry row's VALUE (its var's root), not the var: MEASURED before (build14), a program def whose init
          ;; is not spelled `(fn …)` (cohost.shim/Symbol-intern, a reader conditional) answered its Var, "nil cannot be
          ;; called as a function"; a name the registry lacks reads the session's table
          ;; rt-var-find answers the registry's VALUE under the name (core.vs task-micro: `(rt-var-find " vs-task-micro")`
          ;; is the atom itself) — a session def's, mirrored there; a compiled program def lives in the program's var
          ;; table instead, read through its Var (program-var). MEASURED before: build14 answered rt-nil for
          ;; cohost.shim/Symbol-intern ("nil cannot be called"), build16 trapped reading rt-var-get of the value 1
          (= :g (nth r 0)) (let [k (nth r 1)
                                 g (fn [_] (if @mirror-defs?
                                             (let [v (vs.core/rt-var-find k)]
                                               (if (vs.core/rt-nil? v)
                                                 (let [pv (program-var k)] (if (nil? pv) (get @globals k) (vs.core/prog-h-var-get-forced pv)))
                                                 v))
                                             (get @globals k)))]
                             (if (and @lacking (contains? @declared k)) (fn [_] (as-read k (g nil))) g))
          (= :p (nth r 0)) (let [k (nth r 1)] (fn [_] (program-value k)))  ;; the program's var: its current value
          :else (let [v (nth r 1)] (fn [_] v)))))))

;; ── fn ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- c-arity
  "an arity node -> {:fixed [slot…] :rest slot-or-nil :body compiled}"
  [a]
  (let [ps (kids (.-params a))
        n (count ps)
        variadic (.-variadic a)
        variadic (and variadic (not= variadic 0) (> n 0))]
    (let [fixed (mapv (fn [p] (.-slot p)) (if variadic (subvec ps 0 (dec n)) ps))
          rst (if variadic (.-slot (nth ps (dec n))) nil)
          key (fresh-key)]
      {:fixed fixed :rest rst :key key :body (with-recur-target {:slots fixed :rest rst :key key} (.-body a))})))

(defn- index-arities
  "{:by-n {argc arity} :var the-variadic-arity}"
  [arities]
  {:by-n (into {} (keep (fn [a] (when (nil? (:rest a)) [(count (:fixed a)) a])) arities))
   :var (some (fn [a] (when (some? (:rest a)) a)) arities)})

(defn- pick-arity [ix n]
  (or (get (:by-n ix) n)
      (let [v (:var ix)] (if (and v (>= n (count (:fixed v)))) v nil))))

(defn- bind-params
  "a call's env: the closure's env as the arity's base, then the arguments (a vector)"
  [env arity args]
  (let [fixed (:fixed arity) k (count fixed) key (:key arity)]
    (loop [i 0 e (env+ env key env)]
      (if (< i k)
        (recur (inc i) (env+ e (nth fixed i) (nth args i)))
        (if (some? (:rest arity))
          (env+ e (:rest arity) (let [r (drop k args)] (if (empty? r) nil (seq r))))
          e)))))

(defn- arity-error [cl n]
  (vs.interop/throw! "clojure.lang.ArityException"
                     (str "Wrong number of args (" n ") passed to" (if @lacking " a fn" (str ": " (or (:name cl) "fn"))))))

(defn- run-body
  "runs an arity's body in env until it answers something other than a recur"
  [ar env]
  (let [body (:body ar)]
    (loop [env env]
      (let [r (body env)]
        (if (recur-mark? r) (recur @-recur-env) r)))))

(defn- rest-of
  "the variadic rest of a call with n <= 3 arguments a b c whose arity binds k of them, as a seq (nil if none)"
  [n k a b c]
  (cond (>= k n) nil
        (= k 0) (cond (= n 1) (list a) (= n 2) (list a b) :else (list a b c))
        (= k 1) (if (= n 2) (list b) (list b c))
        :else (list c)))

(defn- frame-name [cl] (or (:name cl) "fn"))

(defn frames
  "the stack trace the last exception left: the names of the interpreted calls it unwound, innermost first"
  []
  (loop [l @-frames out []] (if (nil? l) out (let [p (l)] (recur (nth p 1) (conj out (nth p 0)))))))

(defn reset-frames! [] (reset! -frames nil))

(defn- enter*
  "a call of n <= 3 arguments a b c: binds them straight into the closure's env, no argument vector"
  [cl n a b c]
  (let [ar (pick-arity (:ix cl) n)]
    (if (nil? ar)
      (arity-error cl n)
      (let [fs (:fixed ar) k (count fs)
            e0 (:env cl)
            e (env+ e0 (:key ar) e0)
            e (if (> k 0) (env+ e (nth fs 0) a) e)
            e (if (> k 1) (env+ e (nth fs 1) b) e)
            e (if (> k 2) (env+ e (nth fs 2) c) e)
            e (if (some? (:rest ar)) (env+ e (:rest ar) (rest-of n k a b c)) e)]
        (run-body ar e)))))

(defn enter
  "calls the interpreted fn in cell with n <= 3 arguments, its frame on the chain while it runs"
  [cell n a b c]
  (let [cl @cell prev @-frames]
    (reset! -frames (fn [] [(frame-name cl) prev]))
    (let [r (enter* cl n a b c)]
      (reset! -frames prev)
      r)))

(defn- enter-v
  "calls the interpreted fn in cell with any number of arguments (a vector)"
  [cell args]
  (let [cl @cell prev @-frames n (count args) ar (pick-arity (:ix cl) n)]
    (reset! -frames (fn [] [(frame-name cl) prev]))
    (let [r (if (nil? ar) (arity-error cl n) (run-body ar (bind-params (:env cl) ar args)))]
      (reset! -frames prev)
      r)))

(defn- make-cell
  "a real closure over compiled arities, in a cell {:ix :name :env :f}; a named fn sees itself in its self slot"
  [ix self nm env]
  (let [cell (atom nil)
        ;; ONE shape for every interpreted fn: arms 0..3 bind without an argument vector, the arity check is
        ;; ours (a printed "Wrong number of args"). A single-arity fn value is ~300x cheaper to call in this
        ;; runtime but a wrong-arity call to one TRAPS (the instance ends) — measured — so calls whose callee is
        ;; a def'd fn skip the value and enter the cell instead (fn-cells, c-call). The variadic arm needs MORE
        ;; required params than any fixed arm (a compiled fn with [a b c] and [a b c & m] picks the variadic).
        f (fn ([] (enter cell 0 nil nil nil))
              ([a] (enter cell 1 a nil nil))
              ([a b] (enter cell 2 a b nil))
              ([a b c] (enter cell 3 a b c))
              ([a b c d & more] (enter-v cell (into [a b c d] more))))]
    ;; the frame name: the var a def is making (qualified) when this is that def's fn, else the fn's own name
    (reset! cell {:ix ix
                  :name (let [d (:fn-name @ctx)]
                          (cond (and d (or (nil? nm) (= nm (nth (split-name d) 1)))) d
                                :else nm))
                  :env (if (self-slot? self) (env+ env self f) env)
                  :f f})
    cell))

(defn- fn-node-name
  "the name a fn node carries, or nil. Only a fn of several arities is asked: its name is counted when its node is made. A
   one-arity fn's is written into the finished node and counted by nobody (program_runtime.vs $afnfin), so it is freed
   when the step that made it ends, and what is read there later is whatever took its place: a closure that captured it
   gave back a count it had never taken, and a live block was freed under its owner (MEASURED: `(for [x [1 2] y [3 4]]
   [x y])` 5 wrong counts, a deftype line \"Cannot destructure: (2 0)\"). Its callers name it: a def its var, a letfn its
   binding"
  [n]
  (if (.-multi n) (let [x (.-name n)] (if (string? x) x nil)) nil))

(defn- c-fn-cell
  "a fn node and the name its calls are reported by (nil: the def's that is running, else none) -> (fn [env] cell)"
  [n nm]
  (let [ix (index-arities (if (.-multi n) (mapv c-arity (kids (.-arities n))) [(c-arity n)]))
        self (.-selfSlot n)]
    (fn [env] (make-cell ix self nm env))))

(defn- c-fn [n nm]
  (let [mk (c-fn-cell n nm)] (fn [env] (:f @(mk env)))))

;; ── the other ops ───────────────────────────────────────────────────────────────────────────────────────────

(defn- c-do [n]
  (let [xs (cnodes (.-forms n)) k (count xs)]
    (cond (= k 0) (fn [_] nil)
          (= k 1) (nth xs 0)
          :else (fn [env] (loop [i 0 r nil] (if (< i k) (recur (inc i) ((nth xs i) env)) r))))))

(defn- c-loop [n]
  (let [bs (c-bindings (.-bindings n))
        slots (mapv (fn [b] (nth b 0)) bs)
        key (fresh-key)
        body (with-recur-target {:slots slots :rest nil :key key} (.-body n))]
    (fn [env]
      (loop [e (bind-all bs (env+ env key env))]
        (let [r (body e)]
          (if (recur-mark? r) (recur @-recur-env) r))))))

(defn- c-letfn [n]
  (let [bs (kids (.-bindings n))
        slots (mapv (fn [b] (.-slot b)) bs)
        inits (mapv (fn [b] (let [i (.-init b)] (if (= "fn" (.-op i)) (c-fn i (.-name b)) (cnode i)))) bs)
        body (cnode (.-body n))
        k (count bs)]
    (fn [env]
      (let [cells (mapv (fn [_] (atom nil)) slots)
            env2 (loop [i 0 e env]
                   (if (< i k)
                     (recur (inc i) (env+ e (nth slots i)
                                           (let [c (nth cells i)]
                                             (fn ([] (@c)) ([x] (@c x)) ([x y] (@c x y)) ([x y z] (@c x y z))
                                                 ([x y z w & m] (apply @c x y z w m))))))
                     e))]
        (loop [i 0] (when (< i k) (reset! (nth cells i) ((nth inits i) env2)) (recur (inc i))))
        (body env2)))))

(defn output-limit-abort
  "the exception that stops an evaluation which printed past *output-limit* (vs/repl/OUTPUT-CONTROL.md §5.2)"
  [lim]
  (ex-info (str "output limit reached: the evaluation was stopped after " lim
                " bytes of output (raise *output-limit*, or set it to nil, to print more)")
           {:vs.repl/output-limit lim}))

(defn output-limit-abort? [e]
  (let [d (ex-data e)] (and (map? d) (contains? d :vs.repl/output-limit))))

(defn- c-try [n]
  (let [body (cnode (.-body n))
        catches (kids (.-catches n))
        c0 (if (empty? catches) nil (nth catches 0))
        cbody (if c0 (cnode (.-body c0)) nil)
        cslot (if c0 (.-bindSlot c0) nil)
        fin (let [f (.-finally n)] (if f (cnode f) nil))]
    (fn [env]
      (let [fr @-frames   ;; a caught exception's unwound calls leave the chain
            ;; the finally runs on every way out — here, not through a compiled `finally`: core.vs prog--try-runtime
            ;; skips the finally thunk when the try is left by an exception (MEASURED on a3bf1a9e: `(try (throw
            ;; (ex-info "x" {})) (finally (reset! g 1)))` left g 0, compiled or in the REPL)
            r (try
                (if c0
                  (try (body env)
                       ;; the output limit's abort passes every catch — a program cannot swallow it and loop on
                       ;; silently; its finally blocks still run (below)
                       (catch :default e
                         ;; so does what this evaluator has not got (lack!)
                         (if (or (output-limit-abort? e) (some? @lacked) (lack? e))
                           (throw e)
                           (do (reset! -frames fr) (cbody (if (slot? cslot) (env+ env cslot e) env))))))
                  (body env))
                (catch :default e
                  (when fin
                    (if (or (some? @lacked) (lack? e))
                      (try (fin env) (catch :default _ nil))
                      (fin env)))
                  (throw e)))]
        (if fin (fin env) nil)
        r))))

(defn- def-name [n]
  (let [x (.-name n)] (if (string? x) x (str (current-ns) "/" (.-defName n)))))

(defn- unbound-init?
  "i is the init a def with no init has, (vs.core/prog-h-def-unbound (var name)) (analyzer.vs vs-def, UP1 D1): it gives
   the var no root; nor does a declare's, (vs.core/rt-var-root (var name))"
  [i]
  (and i (= "call" (.-op i))
       (let [f (.-fn i)]
         (and (= "var" (.-op f)) (or (= (.-name f) "vs.core/prog-h-def-unbound") (= (.-name f) "vs.core/rt-var-root"))))))

;; THE CORE'S OWN VARS IN A LINE (2026-12-26). A name's function is the vocabulary's here, and the runtime's Var of it, which
;; `resolve`, `find-var`, `ns-resolve` and the namespaces' maps answer, had no root unless compiled code of this evaluator's wrote
;; that very var. MEASURED before: `((resolve 'map) inc [1])` ended in a NullPointerException and `(map (resolve 'str) [1])` too,
;; where a compiled program answers (2) and ("1").
;; THE ROOT IS THE REGISTRY'S ROW OF THE BARE NAME, which every read of the name as a value in this evaluator's own code takes too:
;; - without it such a read finds the only row that ends in the name, the user's: `(def assoc 1) (def b 2) [assoc b]` and
;;   `(defn inc [x] :mine) (inc 1)` ended in a ClassCastException of this evaluator's own, 1 and :mine called as functions;
;; - a variadic function of the vocabulary reads its own name for six arguments and more, `(apply vector (cons …))`. That read must
;;   not find the function again, or `[1 2 #'inc]` calls itself until the stack ends: from six on its root applies what the name read
;;   as before there was a root, the runtime's own.
;; A NUMBER FUNCTION'S ROOT IS THE ONE ITS BARE NAME READS AS: the analyzer turns `+` into vs.core/num-add (num-name), a name of the
;; vocabulary's too, and only that one knows ratios, big numbers and the 64-bit wrap. MEASURED with the vocabulary's "+" there
;; (2026-12-26): `(reduce #'+ [1/2 1/3])` answered 6, `(map #'/ [1 2 3] [2 2 2])` (0.5 1 1.5), `(apply (resolve '*) (range 1 10))`
;; ran out of memory
(def own-fns "each name whose function in vs.repl.vocab reads the name itself, the number functions and vs.repl.session's own aside
   (test/vs/repl_lack_test.vs holds the two together)"
  {"==" == "agent" agent "aget" aget "alter" alter "alter-meta!" alter-meta! "alter-var-root" alter-var-root "array-map" array-map
   "aset" aset "aset-boolean" aset-boolean "aset-byte" aset-byte "aset-char" aset-char "aset-double" aset-double
   "aset-float" aset-float "aset-int" aset-int "aset-long" aset-long "aset-short" aset-short "assoc!" assoc! "atom" atom
   "await" await "await-for" await-for "binary" binary "bound?" bound? "bytes" bytes "commute" commute "comp" comp
   "concat" concat "conj" conj "disj" disj "disj!" disj! "dissoc" dissoc "dissoc!" dissoc! "distinct?" distinct?
   "every-pred" every-pred "extend" extend "format" format "hash-map" hash-map "hash-set" hash-set "interleave" interleave
   "juxt" juxt "list" list "list*" list* "make-array" make-array "map" map "mapcat" mapcat "mapv" mapv "max-key" max-key
   "merge" merge "merge-with" merge-with "min-key" min-key "partial" partial "ref" ref "restart-agent" restart-agent
   "send" send "send-off" send-off "send-via" send-via "sequence" sequence "slurp" slurp "some-fn" some-fn "sorted-map" sorted-map "sorted-map-by" sorted-map-by
   "sorted-set" sorted-set "sorted-set-by" sorted-set-by "spit" spit "str" str "swap!" swap! "swap-vals!" swap-vals!
   "thread-bound?" thread-bound? "trampoline" trampoline "update" update "update-in" update-in "vary-meta" vary-meta
   "vector" vector "with-bindings*" with-bindings*})

(defn- root-fn [f own]
  (fn ([] (f)) ([a] (f a)) ([a b] (f a b)) ([a b c] (f a b c)) ([a b c d] (f a b c d)) ([a b c d e] (f a b c d e))
      ([a b c d e x & more] (apply own (cons a (cons b (cons c (cons d (cons e (cons x more))))))))))

;; `byte` AND `bytes`: a user's `#'byte` is Clojure's number function, and java.nio.charset.Charset, compiled into this evaluator, makes
;; its byte strings by `(apply bytes (map byte x))`, both read through these vars. So the root of `bytes` takes numbers too, the low byte
;; of each. MEASURED without it (2026-12-26): `(String. (.getBytes "abc" "UTF-8") "UTF-8")` ended in a ClassCastException, "97"
(defn- bytes-root [own] (fn [& parts] (apply own (map (fn [p] (if (number? p) (byte p) p)) parts))))

;; `count` and `subs` read as the analyzer's functions of characters too, and their vars held the runtime's of bytes. MEASURED
;; (2026-12-26): `(#'subs "hello" 1 9)` answered "ello" and `(map #'count ["é"])` (2), where a compiled program throws and says (1).
;; Core functions, each by its symbol, with the vocabulary's name for it: `count` here is no host method (`.count`, a name this
;; file takes from vs.repl.vocab alone: scripts/check-js-roster). Only these two: the others the analyzer reads as functions of its
;; own keep the runtime's in a compiled program too (test/vs/repl_lack_test.vs, of-bytes)
(def ^:private text-names '{count "vs.core/char-count" subs "vs.core/char-subs"})

(defn root-core-vars!
  "once, when the evaluator of `vs -e` is made: gives every runtime Var the vocabulary has a function for, and which has no root of its own, that function"
  []
  (doseq [k (keys @vocab)]
    (let [t (get text-names (symbol k)) n (if (nil? t) (vs.analyzer/num-name k) t) f (get @vocab (if (nil? n) k n))]
      (when (and (fn? f) (or (vs.core/prog-h-core-name? k) (= 0 (.indexOf k "clojure."))))
        (let [v (vs.core/rt-var-named k) own (get own-fns k)]
          (when (or (some? t) (nil? (vs.core/prog-h-var-get-forced v)))
            (vs.core/rt-var-root! v (cond (= k "bytes") (bytes-root own) (and (nil? n) (some? own)) (root-fn f own) :else f)))))))
  nil)

(defn unroot!
  "the var named qn has no root now (a declare: vs.repl.session unroot-declared!)"
  [qn]
  (swap! rooted disj qn)
  nil)

;; ONE REGISTRY (vs-cohost unit 1): a session def mirrored into the program's registry is interned in the program's
;; namespace table too — the var in its namespace's interns, its root the value — so the program's ns-resolve,
;; ns-interns, ns-publics and the analyzer's user-macro lookup (mx-var-fn: prog-h-ns-own) see it as they see a
;; program def. The registry row is written first, as before.
(defn- mirror-def! [qn v]
  (vs.core/rt-var-set! qn v)
  (let [[nsp base] (split-name qn)]
    (when nsp
      (vs.core/prog-h-var-intern (vs.core/prog-h-ns-create! nsp) (symbol base) true v))))

(defn tell-watches!
  "a line's var named qn, whose root was old, has the root x (a def, an alter-var-root): calls the watches add-watch gave the
   program's Var, which the runtime itself calls only when they are a plain compiled fn (rt-clo?), and no fn of a line is one.
   MEASURED before (2026-12-26), where a compiled program prints `1 2` first: `(def y 1) (add-watch #'y :k (fn [_ _ a b]
   (println a b))) (alter-var-root #'y inc)` printed 2 alone"
  [qn old x]
  (when @lacking
    (let [pv (program-var qn) m (if (nil? pv) nil (vs.core/prog-h-vw pv))]
      (when (map? m)
        (doseq [e (get m "watches")] (when-not (vs.core/rt-clo? (val e)) (invoke (val e) [(key e) pv old x]))))))
  nil)

(defn check-root!
  "x as a new root of a line's var qn: refused, before anything of the var is changed, when the validator set-validator! gave it says no"
  [qn x]
  (when @lacking (let [pv (program-var qn)] (when (some? pv) (vs.core/prog-h-var-validate pv x))))
  x)

(defn- c-def [n]
  (let [qn (def-name n)]
    ;; the var exists from here on (Clojure interns at analysis): the init's own references to it — a
    ;; recursive fn — compile to the var, not to a lookup by name on every call
    (when-not (contains? @globals qn) (swap! globals put qn nil))
    (let [i (.-init n)
          mk (if (and i (= "fn" (.-op i))) (c-fn-cell i (fn-node-name i)) nil)     ;; a defn: the var's cell is recorded
          init (if (and i (nil? mk)) (cnode i) nil)
          roots? (not (unbound-init? i))]                        ;; a def with an init gives the var a root
      (when (and (not roots?) (= "vs.core/rt-var-root" (.-name (.-fn i)))) (swap! declared conj qn))
      (fn [env]
        (swap! ctx put :fn-name qn)
        (let [old (get @globals qn)
              v (cond mk (let [cell (mk env)] (swap! fn-cells put qn cell) (:f @cell))
                      init (do (swap! fn-cells cut qn) (init env))
                      :else (do (swap! fn-cells cut qn) nil))]
          (swap! ctx cut :fn-name)
          (when roots? (check-root! qn v))
          (swap! globals put qn v)
          (when roots? (swap! rooted conj qn))
          (when @mirror-defs?
            (if (or roots? (nil? @lacking))
              (do (mirror-def! qn v) (tell-watches! qn old v))
              (let [[nsp base] (split-name qn)]     ;; a declare: the var, with no root of its own yet
                (vs.core/prog-h-var-intern (vs.core/prog-h-ns-create! nsp) (symbol base) false nil))))
          ;; the def answers its var: the program's own when the table holds it (ONE REGISTRY) — stock defonce reads
          ;; `(.hasRoot (def name))` of it — else the REPL's mark
          (let [pv (program-var qn)] (if (nil? pv) (var-mark qn) pv)))))))

(defn- c-map [n]
  (let [ks (cnodes (.-keys n)) vs (cnodes (.-vals n)) k (count ks)]
    (fn [env] (loop [i 0 m {}] (if (< i k) (recur (inc i) (assoc m ((nth ks i) env) ((nth vs i) env))) m)))))

(defn- knob-name
  "the knob a set! target names (*print-length* …), or nil"
  [t]
  (if (= "var" (.-op t)) (let [b (nth (split-name (.-name t)) 1)] (if (contains? knobs b) b nil)) nil))

(defn- set-knob!
  "a setting's set!: the innermost binding of it while one stands (Clojure's set! of a bound var), else the session's"
  [nm x]
  (let [k (get knobs nm)
        v (knob-value nm x)
        fs @bind-frames
        i (loop [i (dec (count fs))]
            (cond (< i 0) -1 (contains? (get (nth fs i) :knobs) k) i :else (recur (dec i))))]
    (if (< i 0)
      (swap! ctx put k v)
      (let [f (nth fs i)] (reset! bind-frames (assoc fs i (assoc f :knobs (assoc (get f :knobs) k v))))))
    v))

(defn set-var-mark!
  "`var-set` of a var (a var-mark), which `(set! v x)` of a var analyzes to (UP1 A5: `(var-set (var v) x)`): a
   setting's set!, else the session's value of the var — as c-set! sets a var target"
  [v x]
  (let [qn (var-mark-name v)
        b (nth (split-name qn) 1)]
    (if (contains? knobs b)
      (set-knob! b x)
      (do (swap! fn-cells cut qn) (swap! globals put qn x) (when (and @lacking @mirror-defs?) (mirror-def! qn x)) x))))

;; ── a REPL var's metadata, root and bindings (UP1 A5: Vars are runtime values; here a var is its var-mark, its
;; value the session's) ────────────────────────────────────────────────────────────────────────────────────────
;; `meta` of a var answers Clojure's map: {:ns :name}, the doc and arglists its def carried (var-meta, which
;; vs.repl.session captures from the defining form), or what reset-meta! / alter-meta! gave it, which replaces the
;; whole map as Clojure's reset-meta! does. MEASURED before: (:doc (meta #'f)) nil and `alter-meta!` / `bound?` /
;; `alter-var-root` … unresolved in the REPL, where a compiled program answered them
(def var-user-meta (atom {}))   ;; "ns/name" -> the map reset-meta! / alter-meta! gave the var

(defn known-meta
  "m, a var's metadata; for a var of Clojure's own that has neither doc nor arglists here, what the runtime's table of them says,
   and a line about one that is not in it goes to the compiler. MEASURED before (2026-12-26): `(:doc (meta #'map))` and
   `(:macro (meta #'when))` printed nothing, exit 0; `(clojure.repl/doc map)`, over the same table, was right"
  [m]
  (let [qn (if (and (map? m) (:ns m) (:name m) (not (contains? m :doc)) (not (contains? m :arglists))) (str (:ns m) "/" (:name m)) "")]
    (if (and (str/starts-with? qn "clojure.") (not (contains? @globals qn)))
      (let [t (vs.core/prog-h-doc-meta qn m)]
        (if (or (contains? t :doc) (contains? t :arglists))
          t
          (do (meet! :op (str "the documentation of " qn)) m)))
      m)))

(defn var-mark-meta [v]
  (let [qn (var-mark-name v)]
    (if (contains? @var-user-meta qn)
      (get @var-user-meta qn)
      (let [sp (split-name qn)
            m (get @var-meta qn)
            ;; a name with no namespace that the session did not define is Clojure's own (#'when, #'*out*). MEASURED before
            ;; (2026-12-26): `(:macro (meta #'when))` was nil and the var's :ns user, where a compiled program says true, clojure.core
            own (if (and (nil? (nth sp 0)) (nil? m)) (program-var-any (str "clojure.core/" qn)) nil)
            base (if (nil? own) {:ns (the-ns (symbol (or (nth sp 0) (current-ns)))) :name (symbol (nth sp 1))} (meta own))
            base (if (string? (:doc m)) (assoc base :doc (:doc m)) base)]
        (known-meta (if (seq (:arglists m)) (assoc base :arglists (seq (:arglists m))) base))))))

(defn reset-var-mark-meta! [v m] (swap! var-user-meta put (var-mark-name v) m) m)

(defn- frame-of
  "the index of the oldest binding frame that set the var named qn, or nil"
  [qn]
  (let [fs @bind-frames]
    (loop [i 0]
      (cond (>= i (count fs)) nil
            (some (fn [o] (= qn (nth o 0))) (get (nth fs i) :vars)) i
            :else (recur (inc i))))))

(defn var-mark-thread-bound? [v] (some? (frame-of (var-mark-name v))))
(defn var-mark-bound? [v]
  (let [qn (var-mark-name v)] (or (contains? @globals qn) (some? (frame-of qn)))))

;; a var's ROOT: the session's value, or, while a binding is in force, the value its oldest binding put aside (and
;; restores at its pop) — what alter-var-root and with-redefs replace, as Clojure's do
(defn var-mark-root [v]
  (let [qn (var-mark-name v) i (frame-of qn)]
    (if (nil? i)
      (get @globals qn)
      (nth (first (filter (fn [o] (= qn (nth o 0))) (get (nth @bind-frames i) :vars))) 1))))

(defn set-var-mark-root! [v x]
  (let [qn (var-mark-name v) i (frame-of qn)]
    (if (nil? i)
      (do (swap! fn-cells cut qn) (swap! globals put qn x) (when (and @lacking @mirror-defs?) (mirror-def! qn x)))
      (let [f (nth @bind-frames i)]
        (swap! bind-frames put i
               (assoc f :vars (mapv (fn [o] (if (= qn (nth o 0)) [qn x nil] o)) (get f :vars))))))
    x))

(defn with-redefs-var-marks
  "`with-redefs-fn`: each var's root replaced for f's call, and every one put back after it, a throw included"
  [m f]
  (let [ks (vec (keys m))
        olds (mapv var-mark-root ks)]
    (doseq [k ks] (set-var-mark-root! k (get m k)))
    (try (invoke f [])
         (finally (dotimes [i (count ks)] (set-var-mark-root! (nth ks i) (nth olds i)))))))

(defn var-mark-bindings
  "`get-thread-bindings`: every var a binding in force set, to its value now"
  []
  (reduce (fn [acc f] (reduce (fn [a o] (assoc a (var-mark (nth o 0)) (get @globals (nth o 0)))) acc (get f :vars)))
          {} @bind-frames))

(def ^:private stream-vars #{"*out*" "*err*" "*in*"})

(defn push-bindings!
  "`push-thread-bindings`: m maps the names `binding` spells (or vars) to values. A print setting binds in the frame;
   a var the session defines is set, its old value and defn cell kept for the pop. Anything else is refused before
   anything is bound."
  [m]
  (let [es (vec (seq m))
        [kn vs rt] (loop [i 0 kn {} vs [] rt {}]
                  (if (< i (count es))
                    (let [e (nth es i) k (nth e 0) v (nth e 1)
                          ;; a program Var (`(var x)` of a mirrored def answers the program's own Var: var-row-value) is named as its
                          ;; mark is. MEASURED before (cohost REPL, 2026-12-04): `(def ^:dynamic *q* 0) (binding [*q* 1] *q*)` in a
                          ;; loaded file refused "Unable to resolve var: #'c1/*q* in this context"
                          nm (cond (var-mark? k) (var-mark-name k) (var? k) (subs (str k) 2) :else (str k))
                          base (nth (split-name nm) 1)]
                      (if (contains? knobs base)
                        (recur (inc i) (assoc kn (get knobs base) (knob-value base v)) vs rt)
                        (let [r (resolve-key nm)
                              pv (if (and r (= :g (nth r 0))) nil (if (var? k) k (program-var-any nm)))]
                          (cond
                            (and r (= :g (nth r 0))) (recur (inc i) kn (conj vs [(nth r 1) v]) rt)
                            ;; a var the program holds and the session does not define (a compiled library's, or
                            ;; clojure.core's *ns*): a thread binding of the program's own Var, which its compiled
                            ;; readers see, popped with the frame. MEASURED before (cohost.shim, 2026-12-04):
                            ;; `(binding [host/*raw-macro-output* true] …)` refused "Unable to resolve var"
                            pv (recur (inc i) kn vs (assoc rt pv v))
                            ;; clojure.core's streams: the runtime's own vars, so what compiled code prints goes there too, and
                            ;; vs.repl.session out-raw!. MEASURED before (2026-12-25): `(binding [*out* *err*] …)` was refused
                            (contains? stream-vars base) (recur (inc i) kn vs (assoc rt (vs.core/rt-var-named base) v))
                            :else (lack! (str "Unable to resolve var: " nm " in this context") {:vs.repl/unresolved nm})))))
                    [kn vs rt]))
        saved (mapv (fn [qv] (let [qn (nth qv 0) old [qn (get @globals qn) (get @fn-cells qn)]]
                               (swap! globals put qn (nth qv 1))
                               ;; a mirrored def is read from the registry row and the program's Var (c-var), so the
                               ;; binding is set there too, and put back at the pop. MEASURED before (cohost boot module,
                               ;; 2026-12-04): `(def ^:dynamic *z* 0) (binding [*z* 1] *z*)` answered 0
                               (when @mirror-defs? (mirror-def! qn (nth qv 1)))
                               (swap! fn-cells cut qn)
                               old))
                    vs)]
    (when (seq rt) (push-thread-bindings rt))
    (swap! bind-frames conj {:knobs kn :vars saved :rt (boolean (seq rt))})
    nil))

(defn pop-bindings!
  "`pop-thread-bindings`: the innermost frame goes, the vars it set restored (no frame: nothing)"
  []
  (let [fs @bind-frames n (count fs)]
    (when (> n 0)
      (when (get (nth fs (dec n)) :rt) (pop-thread-bindings))
      (let [vs (get (nth fs (dec n)) :vars)]
        (loop [i (dec (count vs))]
          (when (>= i 0)
            (let [o (nth vs i) qn (nth o 0) cell (nth o 2)]
              (swap! globals put qn (nth o 1))
              (when @mirror-defs? (mirror-def! qn (nth o 1)))
              (if cell (swap! fn-cells put qn cell) (swap! fn-cells cut qn))
              (recur (dec i)))))
        (reset! bind-frames (subvec fs 0 (dec n))))))
  nil)

(defn unwind-bindings!
  "every frame popped: the evaluation is over, and nothing it bound outlives it"
  []
  (loop [] (when (> (count @bind-frames) 0) (pop-bindings!) (recur))))

(defn- c-set! [n]
  (let [t (.-target n) v (cnode (.-val n)) kn (knob-name t)]
    (cond
      kn (fn [env] (set-knob! kn (v env)))
      (= "var" (.-op t))
      (let [[nsp _] (split-name (.-name t))
            qn (if nsp (.-name t) (str (current-ns) "/" (.-name t)))]
        (fn [env] (let [x (v env)] (swap! fn-cells cut qn) (swap! globals put qn x) x)))
      :else (do (meet! :op "set! of a field")
                (fn [_] (lack! "set! of a field is not supported in the REPL" {}))))))

;; THE METHOD CALLS (L15 C4-C7). A compiled program's `(.m x a …)` of a served m is
;; `(if <x a shim instance> (vs.interop/invoke x "m" a …) (.m x a …))` (analyzer.vs java-served-node): the analyzer's
;; test is evaluated like any other node and only the untaken-by-a-shim branch, the interop node, comes here. The table is
;; the compiled path's served set at exactly its served arities (ground.json h.c0 / h.c1 / h.c2: toLowerCase 0;
;; charCodeAt indexOf includes startsWith charAt endsWith lastIndexOf 1; substring slice 1 2; replace 2) — never a name
;; or an arity the compiled path does not serve (the REPL would answer where AOT refuses). A collection's count / nth /
;; get are Clojure's (IPersistentCollection.count, Indexed.nth, ILookup.valAt) on a collection that is no shim instance.
;; Anything else — an unserved name, a served name at another arity, a shim instance — is the reflective call
;; vs.interop/invoke*, the same the analyzer emits for an unserved name: its value, or Clojure's catchable
;; IllegalArgumentException "No matching method m found taking k args for class C" (MEASURED before: `(.substring "abc" 1)`
;; answered "Wrong number of args (2) passed to a fn", `(.toUpperCase "abc")` "Unable to resolve symbol:
;; vs.interop/invoke").
;; the tables are vs.repl.vocab's, generated from the compiled path's own sources (vs/repl/gen-vocab.py over
;; scripts/check-js-roster's readers): served-methods {name {arity fn}}, coll-methods, js-arms {name fn}
(defn- shim-instance? [t] (vs.interop/java-object? t))   ;; a map naming its class, or an instance marked as no map

(defn- c-interop [n]
  (let [target (cnode (.-target n))
        m (let [x (str (.-method n))] (if (str/starts-with? x ".") (subs x 1) x))
        as (cnodes (.-args n))
        k (count as)
        f (get (get vs.repl.vocab/served-methods m) k)
        cm? (contains? vs.repl.vocab/coll-methods m)]
    (when (and @lacking (not f)) (meet! :method m))
    (fn [env]
      (let [t (target env)
            args (run-all as env)]
        (cond
          (and f (not (shim-instance? t)) (if cm? (coll? t) true)) (apply f t args)
          :else (invoke-method t m args))))))

;; THE js/ NAMES a program may spell (L15 C1/C2; vs/docs/abi.md §The js/ names): vs.repl.vocab/js-arms, every row the
;; artifact serves as a compiled direct call at its arities, so the REPL answers what a compiled program answers; a
;; JS-ALIASES name (js/fetch) is its library's var; any other js/ name is refused as the analyzer refuses it in a compiled
;; program, "Unable to resolve symbol: js/<name> in this context" (MEASURED before: `(js/Math.abs -3)` answered "the REPL
;; does not evaluate a(n) js-var form (JavaScript interop)").
(defn- c-js-var [n]
  (let [nm (str (.-name n))]
    (cond
      (= nm "undefined") (fn [_] nil)
      (contains? vs.repl.vocab/js-arms nm) (let [v (get vs.repl.vocab/js-arms nm)] (fn [_] v))
      (contains? vs.repl.vocab/js-aliases nm) (let [q (get vs.repl.vocab/js-aliases nm)] (fn [_] (resolve-var q)))
      :else (fn [_] (lack! (str "Unable to resolve symbol: js/" nm " in this context") {:vs.repl/unresolved (str "js/" nm)})))))

(defn- c-interop-prop [n]
  (let [target (cnode (.-target n)) prop (.-prop n)]
    (fn [env]
      (let [t (target env)]
        (cond
          (map? t) (get t (keyword prop))
          (and (string? t) (= prop "length")) (.-length t)
          :else (lack! (str "property ." prop " is not supported on this value in the REPL") {:prop prop}))))))

(defn cnode
  "an analyzed node -> its closure (fn [env] value)"
  [n]
  (let [op (.-op n)]
    (cond
      (= op "call") (c-call n)
      (= op "local") (let [s (.-slot n)] (fn [env] (env s)))
      (= op "var") (c-var n)
      (= op "literal") (let [v (form-val (.-value n))] (fn [_] v))
      (= op "if") (let [t (cnode (.-test n)) th (cnode (.-then n)) e (let [x (.-else n)] (if (nil? x) nil (cnode x)))]
                    (fn [env] (if (t env) (th env) (if e (e env) nil))))
      (= op "do") (c-do n)
      (= op "let") (let [bs (c-bindings (.-bindings n)) body (cnode (.-body n))] (fn [env] (body (bind-all bs env))))
      (= op "loop") (c-loop n)
      (= op "recur") (c-recur n)
      (= op "fn") (c-fn n (fn-node-name n))
      (= op "def") (c-def n)
      (= op "vector") (let [xs (cnodes (.-items n))] (fn [env] (run-all xs env)))
      (= op "set") (let [xs (cnodes (.-items n))] (fn [env] (set (run-all xs env))))
      (= op "map") (c-map n)
      (= op "quote") (let [v (form-val (.-form n))] (fn [_] v))
      (= op "throw") (let [m (unknown-alias (.-expr n))]
                       (if m (fn [_] (refuse! m)) (let [x (cnode (.-expr n))] (fn [env] (throw (x env))))))
      (= op "try") (c-try n)
      (= op "letfn") (c-letfn n)
      ;; ONE REGISTRY (vs-cohost unit 1): with the session's defs mirrored into the program's table, `(var x)` is the
      ;; program's own Var when the table holds it — the value compiled code takes (alter-var-root, alter-meta!,
      ;; var-get, a host adapter's mark-macro!); the REPL's mark stands only for a name the table has not. MEASURED
      ;; before: cohost's `(. (var defn) (setMacro))` handed the mark (a symbol `#'ns/x`) to compiled code —
      ;; "cannot cast string"
      (= op "var-ref") (let [qn (let [nm (.-name n) [nsp _] (split-name nm)] (if nsp nm (str (current-ns) "/" nm)))
                             mark (var-mark qn)]
                         (fn [_] (let [pv (program-var qn)] (if (nil? pv) mark pv))))
      (= op "set!") (c-set! n)
      (= op "ns") (fn [_] nil)
      (= op "interop-prop") (c-interop-prop n)
      (= op "interop") (c-interop n)
      (= op "js-var") (c-js-var n)
      :else (do (meet! :op (str "a form of the kind " op))
                (fn [_] (lack! (str "the REPL does not evaluate a(n) " op " form (JavaScript interop)") {:vs.repl/op op}))))))

(defn ev
  "evaluates one analyzed node (in the empty env, or env): compiles it, then runs it"
  ([n] ((cnode n) root-env))
  ([n env] ((cnode n) env)))
