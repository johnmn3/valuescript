(ns vs.repl.session
  "vs.repl.session — a REPL session over the stay-alive engine (vs/repl/REPL-DECISIONS.md): input text in, results
   out, the instance's vars kept between inputs.

   `eval-input` takes one input (any number of forms) and answers a vector of results, one per form —
   {:value v :printed \"…\"} or {:error \"…\" :exception x} — writing the forms' output through the session's
   :out function as it happens. Each form: the read check (vs.repl.read — the reader traps on some malformed
   input), the compiler's reader, the REPL's own forms (`ns`, `doc`), the compiler's analyzer, the evaluator
   (vs.repl.eval); every step after the check runs under the runtime's catch-all (`rt-try-any`), so a program
   exception, an analyzer error and a runtime trip alike are printed and the session continues (ruling 8). A wasm
   trap ends the instance; the host rebuilds the session from the journal (ruling 2).

   Sessions are binding sets over ONE runtime (ruling 6): vars, loaded namespaces and namespace aliases are the
   instance's; *ns*, *1 *2 *3 *e are a session's. `require` loads a namespace from source on the classpath —
   VS_REPL_PATH and the project's deps.edn :paths / :local/root deps — in this instance, mid-session (ruling 7)." {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.repl.eval :as ev]
            [vs.repl.print :as pr]
            [vs.repl.read :as rd]
            [vs.interop]
            [cohost.core-rest :as core-rest]
            [vs.repl.vocab :as vocab])
  (:refer-clojure :exclude [bytes]))

;; ── the instance's namespaces, journal, classpath ───────────────────────────────────────────────────────────

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  unfetched)

(def namespaces (atom {}))          ;; ns name -> the analyzer's NsContext
(def loaded (atom #{}))             ;; namespaces loaded from source
(def journal (atom []))             ;; completed inputs, in order: {:session id :ns … :text …}
(def classpath (atom []))           ;; absolute source roots

(def ^:private more-core-names
  "clojure.core's names the analyzer's roster lacks and the vocabulary serves (-overrides); pmap is VS's macro, and the
   function where it stands as a value"
  ["pmap" "iteration" "doubles" "floats" "to-array-2d" "*compiler-options*" "*fn-loader*"])

(defn- refer-more-core!
  "more-core-names referred in context c, but for a name the namespace's own ns form refers or excludes"
  [c]
  (doseq [n more-core-names]
    (when-not (or (vs.analyzer-scope/nsc-resolve-refer-var c n) (vs.analyzer-scope/nsc-excluded? c n))
      (vs.analyzer-scope/nsc-add-refer! c n (str "clojure.core/" n)))))

(defn nsc-for
  "the NsContext of namespace `nm`, made on first use"
  [nm]
  (or (get @namespaces nm)
      (let [c (vs.analyzer-scope/nsc-new (if (= nm "user") nil nm))]
        ;; the session vars resolve through the analyzer as this namespace's defs (a user program cannot build
        ;; the analyzer's allowUnresolved options object: vs/repl/REPL-DECISIONS.md, E10)
        (doseq [v (ev/all-own-names)] (vs.analyzer-scope/nsc-add-def! c v))
        (refer-more-core! c)
        (swap! namespaces assoc nm c)
        ;; the analyzer's registry of namespaces (UP1 C2): a later `:refer :all` / `use` of nm refers its defs
        (vs.analyzer-scope/nsc-register! c)
        ;; ONE REGISTRY (vs-cohost unit 1): the program's namespace table knows the session's namespace from its
        ;; first use, so the program's find-ns / the-ns / ns-resolve / ns-interns answer for it (MEASURED before:
        ;; `(ns-resolve 'cohost.core 'y)` after `(eval '(in-ns 'cohost.core))` threw "No namespace: cohost.core")
        ;; — and, the other way, a namespace the program already interned (a compiled library's) gives the context
        ;; every name of its table, not only the def / defn heads the launcher listed: a defrecord's ->Rec / map->Rec,
        ;; a runtime intern (MEASURED before: `cohost.adapter/->SB` resolved program-side and the session's analyzer
        ;; refused it, "Unable to resolve symbol")
        (if (vs.core/prog-h-ns-known? nm)
          (doseq [k (keys (ns-interns (symbol nm)))] (vs.analyzer-scope/nsc-add-def! c (str k)))
          (vs.core/prog-h-ns-create! nm))
        c)))

(def default-output-limit
  "bytes an evaluation may print before its output is cut (vs/repl/OUTPUT-CONTROL.md)"
  65536)

(defn new-session []
  {:ns "user" :*1 nil :*2 nil :*3 nil :*e nil
   :print-length nil :print-level nil :output-limit default-output-limit})

(def knob-keys [:print-length :print-level :output-limit])

;; ── output: the printer's bounds, and the evaluation's output budget ────────────────────────────────────────
;; vs/repl/OUTPUT-CONTROL.md. Two lines of defense: every value the REPL prints goes through vs.repl.print/render,
;; whose walk honors *print-length* / *print-level* and stops at a byte budget (an infinite seq ends there); and
;; everything an evaluation writes passes `out!`, which holds the evaluation to *output-limit* bytes, writes the
;; marker once, and stops the evaluation (vs.repl.eval/output-limit-abort, which a program's try cannot catch).

(defn print-opts
  "the printer's bounds for the evaluation running now, [*print-length* *print-level* *output-limit*]: each its
   innermost `binding` (vs.repl.eval/knob), else the session's setting — the one place every printer path (values,
   print functions, string printers, error data) reads them. A vector, not a map: a map built per print costs ~95 us
   here (vs.repl.print's header)"
  []
  [(ev/knob :print-length) (ev/knob :print-level) (ev/knob :output-limit)])

(defn truncation-marker
  "the text that ends cut output: `… [output truncated at N bytes]`"
  [lim]
  (str "… [output truncated at " lim " bytes]"))

;; text written while *out* is bound to a writer of the program's (with-out-str, binding) is that writer's: the runtime's
;; own print, which writes to *out*. MEASURED before (2026-12-25, fdeb927f7de, `vs -e`): `(with-out-str (print "x"))`
;; went to the compiled route, 80 s
(defn- out-bound? [] (let [w *out*] (not (and (vs.core/rt-stream? w) (= 1 (vs.core/rt-stream-kind w))))))
(defn- out-raw! [s] (let [f (:out @ev/ctx)] (if f (f s) (print s))))

(defn- ends-nl? [s] (and (> (.-length s) 0) (= 10 (.charCodeAt s (dec (.-length s))))))

;; The running evaluation's budget: bytes written, whether it was cut, whether the output is at a line start. Atoms
;; of their own, reset by eval-input — not keys of the session context: a write updates them, and an assoc into the
;; session map costs ~55 us against ~2 us for two atoms (MEASURED, 100,000 writes, compiled probes). One evaluation
;; runs at a time in an engine (the terminal's loop; nREPL's host writes one request at a time).
(def ^:private out-used (atom 0))
(def ^:private out-cut? (atom false))
(def ^:private out-bol? (atom true))
;; the abort is unwinding the form that hit the limit: what its finally blocks write is dropped, not aborted again
(def ^:private out-stop? (atom false))

(defn- out-reset! [] (reset! out-used 0) (reset! out-cut? false) (reset! out-bol? true) (reset! out-stop? false))

(defn- limit [] (ev/knob :output-limit))

(defn- out-room
  "the bytes this evaluation may still print; nil: no limit"
  []
  (let [lim (limit)] (if (nil? lim) nil (max 0 (- lim @out-used)))))

(defn- abort!
  "stops the evaluation: it printed past *output-limit* (OUTPUT-CONTROL.md §5.2)"
  []
  (reset! out-stop? true)
  (throw (ev/output-limit-abort (limit))))

(defn- out-cut!
  "writes head (what still fits), then the marker on its own line — once — and stops the evaluation"
  [head]
  (let [at-bol (if (> (.-length head) 0) (ends-nl? head) @out-bol?)]
    (reset! out-used (+ @out-used (.-length head)))
    (reset! out-cut? true)
    (out-raw! (str head (if at-bol "" "\n") (truncation-marker (limit)) "\n"))
    (abort!)))

(defn- out-spent!
  "a write once the budget is spent: dropped while the stopped form unwinds (its finally blocks run whole); a later
   form of the same input that prints is stopped the same way"
  []
  (when-not @out-stop? (abort!)))

(defn- out!
  "writes s to the session's output, within the evaluation's budget"
  [s]
  (if @out-cut?
    (out-spent!)
    (let [room (out-room) n (.-length s)]
      (cond
        (= n 0) nil
        (out-bound?) (print s)   ;; a string the program collects is no output: outside the budget
        (or (nil? room) (<= n room)) (do (reset! out-used (+ @out-used n)) (reset! out-bol? (ends-nl? s)) (out-raw! s))
        :else (out-cut! (.slice s 0 (pr/utf8-floor s room))))))
  nil)

(defn- join-bounded
  "xs printed as print / pr print them (readably? is pr's mode) and joined by a space, under *print-length* /
   *print-level* and a budget of room bytes (nil: none) -> [text cut?]. Each value goes through the bounded printer
   with what the budget has left, so an infinite seq stops at the budget instead of hanging"
  [xs readably? room]
  (let [[len lvl _] (print-opts)]
    (loop [xs (seq xs) parts [] used 0]
      (if (nil? xs)
        [(apply bytes parts) false]
        (let [sep (if (= 0 (count parts)) "" " ")
              left (if (nil? room) nil (- room used (.-length sep)))]
          (if (and left (< left 0))
            [(apply bytes parts) true]
            (let [[t cut] (pr/render* (first xs) len lvl left readably?)]
              (if cut
                [(apply bytes (conj parts sep t)) true]
                (recur (next xs) (conj parts sep t) (+ used (.-length sep) (.-length t)))))))))))

(defn- out-values!
  "xs as print / pr write them, then end — ONE write, as one `out` message in nREPL"
  [xs readably? end]
  (if @out-cut?
    (out-spent!)
    (if (not-any? pr/printed-coll? xs)
      ;; no collection among them (the common `(println i)`): one print-str / pr-str, as the runtime's own print,
      ;; held to the budget by out! — the walk's state is for values that might not end
      (out! (if (nil? xs) end (str (if readably? (apply pr-str xs) (apply print-str xs)) end)))
      (let [[t cut] (join-bounded xs readably? (out-room))]
        (if cut (out-cut! t) (out! (str t end)))))))

(defn- printed
  "a value as the REPL shows it: the bounded printer, the marker when the budget cut it"
  [v]
  (let [[len lvl lim] (print-opts)
        [t cut] (pr/render* v len lvl lim true)]
    (if cut (str t (truncation-marker lim)) t)))

;; ── the REPL's own functions (over the runtime's) ───────────────────────────────────────────────────────────

(defn- r-println [& xs] (out-values! xs false "\n"))
(defn- r-print [& xs] (out-values! xs false ""))
(defn- r-prn [& xs] (out-values! xs true "\n"))
(defn- r-pr [& xs] (out-values! xs true ""))
(defn- r-newline [] (out! "\n"))
(defn- r-printf [& xs] (out! (apply format xs)))
;; `(time e)`'s expansion, core.vs prog--time*--1, its line through the session's output
(defn- r-time* [f]
  (let [t0 (System/nanoTime)
        r (f)]
    (r-prn (str "Elapsed time: " (/ (- (System/nanoTime) t0) 1000000.0) " msecs"))
    r))

;; the string-answering printers honor *print-length* / *print-level*, as Clojure's do, and — a VS extension: Clojure's
;; have no byte cap — answer at most *output-limit* bytes, then the marker (OUTPUT-CONTROL.md §2), so `(pr-str (range))`
;; with both knobs nil answers instead of running forever. *output-limit* nil: no cap, Clojure's string.
(defn- strs [xs readably?]
  (let [lim (limit)
        [t cut] (join-bounded xs readably? lim)]
    (if cut (str t (truncation-marker lim)) t)))
(defn- r-pr-str [& xs] (strs xs true))
(defn- r-prn-str [& xs] (str (strs xs true) "\n"))
(defn- r-print-str [& xs] (strs xs false))
(defn- r-println-str [& xs] (str (strs xs false) "\n"))

(defn- r-read-string [s]
  (let [why (rd/check s)]
    (if why (throw (ex-info (str "read-string: " why) {:vs.repl/read-error why})) (read-string s))))

(defn- builtin-ns? [nm]
  (or (= nm "clojure.core") (= nm "vs.core") (= nm "user")
      ;; the namespaces core.vs serves (vs.analyzer-scope carried-publics), and clojure.test, whose macros are the
      ;; analyzer's (clj-test-head?): none is read from Clojure's own source, as the compiled route reads none. MEASURED
      ;; before (2026-12-25, fdeb927f7de, `vs -e`): `(require '[clojure.pprint :as pp])` answered "Could not locate
      ;; clojure/pprint.vs on the classpath"
      (= nm "clojure.test") (some? (vs.analyzer-scope/carried-publics nm))
      (some (fn [k] (str/starts-with? k (str nm "/"))) (keys @ev/vocab))))

(defn- ns->path [nm] (str/replace (str/replace nm "." "/") "-" "_"))

(defn- try-slurp [path]
  (let [r (vs.core/rt-try-any (fn [] (slurp path)))]
    (if (or (vs.core/rt-thrown? r) (vs.core/rt-trip? r)) nil r)))

(defn find-source
  "[path text] of namespace nm's source on the classpath, or nil"
  [nm]
  (let [rel (ns->path nm)]
    (some (fn [root]
            (some (fn [ext]
                    (let [p (str root "/" rel ext) t (try-slurp p)]
                      (if (string? t) [p t] nil)))
                  [".vs" ".clj" ".cljc" ".cljs"]))   ;; VSv1 loader.js:491-495's order; the launcher's lib_path reads the same (L11 C16)
          @classpath)))

(declare eval-text)

;; THE LANGUAGE'S OWN ROOTS, last on every session's classpath as the compiled route has them (vs.main.compose lib-roots):
;; <vsroot>/src (clojure.java.io, the Java classes' files) and Clojure's distribution (clojure.core.protocols,
;; clojure.data, clojure.zip …). MEASURED before (2026-12-25, fdeb927f7de, `vs -e`): `(require 'clojure.java.io)`
;; answered "Could not locate clojure/java/io.vs on the classpath"
(defn- language-roots []
  (let [r (or (System/getenv "VSROOT") "")]
    (if (= r "") [] [(str r "/src") (str r "/vendor/cohost/resources/cohost/clojure-1.12.0")])))

(defn load-ns!
  "loads namespace nm from source into this instance (once); its errors are raised"
  [nm]
  (if (or (contains? @loaded nm) (builtin-ns? nm))
    nil
    (let [src (find-source nm)]
      (if (nil? src)
        (throw (ex-info (str "Could not locate " (ns->path nm) ".vs on the classpath " (pr-str @classpath)
                             (if (seq @unfetched)
                               (str "; git deps not fetched (run the Clojure CLI once to fetch them): "
                                    (str/join ", " (map (fn [[l sha]] (str l "@" sha)) @unfetched)))
                               ""))
                        {:vs.repl/ns nm}))
        (let [saved @ev/ctx]
          (swap! loaded conj nm)
          (reset! ev/ctx (assoc saved :ns "user"))
          (let [rs (eval-text (nth src 1) nil true)
                stop (some (fn [r] (when (:abort r) r)) rs)
                bad (some (fn [r] (when (:error r) r)) rs)]
            ;; back to the requiring namespace and its *1 …; the settings carry on (and the output budget, which is
            ;; the evaluation's, not the context's)
            (reset! ev/ctx (merge saved (select-keys @ev/ctx knob-keys)))
            (cond
              ;; the file printed past the limit: the requiring evaluation is stopped too, by the same abort
              stop (do (swap! loaded disj nm) (reset! out-stop? true) (throw (:exception stop)))
              bad (do (swap! loaded disj nm)
                      (throw (ex-info (str "Error loading " nm " (" (nth src 0) "): " (:error bad)) {:vs.repl/ns nm})))
              :else nil)))))))

(defn- spec-parts
  "a require spec -> [ns-name {:as … :refer …}]"
  [spec]
  (if (vector? spec)
    [(str (nth spec 0)) (loop [i 1 m {}] (if (< (inc i) (count spec)) (recur (+ i 2) (assoc m (nth spec i) (nth spec (inc i)))) m))]
    [(str spec) {}]))

;; a spec that names a JavaScript module — a string head `["my-npm-pkg" :as p]`, or a symbol marked ^:js / ^{:npm/version …} —
;; is refused, naming the module: there is no JavaScript host on this runtime (vs/docs/architecture.md "What is not here";
;; the RAM-07 ruling), and the first-round contract is that a dependency that cannot be served is named, never a silent
;; miss. The compile-time leg raises the same at the ns form (analyzer.vs js-module-refusal). L11 C20.
(defn- js-module-spec? [spec]
  (if (vector? spec)
    (let [h (nth spec 0)]
      (if (and (string? h) (not (symbol? h)))
        true
        (let [m (if (symbol? h) (meta h) nil)]
          (if (map? m) (boolean (or (:js m) (:npm/version m))) false))))
    false))

(defn- refuse-js-module [nm]
  (throw (vs.core/prog-h-throwable "java.lang.UnsupportedOperationException"
                                   (str "No JavaScript host on this runtime: " nm " (vs/docs/architecture.md)"))))

;; THE RUNTIME'S NAMESPACE DB (core.vs prog-h-ns-load!'s maps: "aliases" sym -> namespace, "refers" sym -> "ns/name"):
;; what ns-resolve, ns-refers, ns-aliases and resolve read at run time. The session's own require / refer / alias / use
;; wrote only the analyzer's context, so a run-time reflection of them answered nothing. MEASURED before
;; (up1_ns_reflection_test under the REPL, CP17): `(ns-resolve 'user 'st6/upper-case)` after `(require '[clojure.string
;; :as st6])`, `(ns-refers 'user)` after `(refer 'clojure.string)` or `(require '[clojure.set :refer :all])`, and
;; `(ns dst.xapp (:use [src.xa]))` over run-time interns — each false or a throw
(declare publics-of)

(defn- rt-alias! [cur a target]
  (vs.core/prog-h-ns-create! cur)
  (vs.core/prog-h-ns-assoc-in! cur "aliases" (fn [al] (assoc al (symbol (str a)) (vs.core/rt-ns-of (str target))))))
(defn- rt-refers! [cur pairs]
  (when (seq pairs)
    (vs.core/prog-h-ns-create! cur)
    (vs.core/prog-h-ns-assoc-in! cur "refers" (fn [rf] (reduce (fn [m [k q]] (assoc m (symbol (str k)) q)) rf pairs)))))

(defn- require-one [spec]
  (when (js-module-spec? spec) (refuse-js-module (str (nth spec 0))))
  (let [[nm opts] (spec-parts spec)
        nsc (nsc-for (ev/current-ns))]
    (load-ns! nm)
    (vs.core/prog-h-ns-create! nm)   ;; a required namespace exists at run time (find-ns, ns-name; c2331)
    (when-let [a (:as opts)]
      (vs.analyzer-scope/nsc-add-alias! nsc (str a) nm)
      (rt-alias! (ev/current-ns) a nm))
    (let [r (:refer opts)
          names (cond (= r :all) (seq (publics-of nm)) (sequential? r) (map str r) :else nil)]
      (doseq [s names] (vs.analyzer-scope/nsc-add-refer! nsc s (str nm "/" s)))
      (rt-refers! (ev/current-ns) (map (fn [s] [s (str nm "/" s)]) names)))))

(defn- r-require [& specs]
  (doseq [s specs] (when-not (keyword? s) (require-one s)))
  nil)

;; refer / use / alias at run time, Clojure 1.12's (UP1 C2): a namespace's publics are its vars as the session sees
;; them — the REPL's own, the program's (vs.repl.eval program-vars), a carried namespace's rows (the vocabulary). The
;; session keeps no var's privacy, so a private name is referred as a public one (Clojure: "x is not public").
(defn- publics-of [nm]
  (let [p (str nm "/")]
    (set (keep (fn [k] (when (str/starts-with? k p) (subs k (count p))))
               (concat (keys @ev/globals) (keys @ev/program-vars) (keys @ev/vocab))))))

(defn- r-refer [ns-sym & filters]
  (let [nm (str ns-sym)
        fs (apply hash-map filters)
        pubs (publics-of nm)
        ;; the core's publics are its roster, which no key of globals / program-vars / vocab spells with its namespace: a
        ;; name referred from vs.core / clojure.core resolves at use (the analyzer's core arm), so the check is skipped
        core? (or (= nm "vs.core") (= nm "clojure.core"))]
    (when-not (or (contains? @loaded nm) (contains? @namespaces nm) (seq pubs) core?)
      (throw (vs.core/prog-h-throwable "java.lang.Exception" (str "No namespace: " nm))))
    (let [nsc (nsc-for (ev/current-ns))
          rename (or (:rename fs) {})
          exclude (set (map str (:exclude fs)))
          to-do (if (= :all (:refer fs)) (seq pubs) (or (:refer fs) (:only fs) (seq pubs)))]
      (doseq [x to-do]
        (let [s (str x)]
          (when-not (contains? exclude s)
            (when-not (or core? (contains? pubs s))
              (throw (vs.core/prog-h-throwable "java.lang.IllegalAccessError" (str s " does not exist"))))
            (vs.analyzer-scope/nsc-add-refer! nsc (str (get rename (symbol s) s)) (str nm "/" s))
            (rt-refers! (ev/current-ns) [[(str (get rename (symbol s) s)) (str nm "/" s)]]))))
      nil)))

(defn- r-use [& specs]
  (doseq [s specs]
    (when-not (keyword? s)
      (require-one s)
      (let [[nm opts] (spec-parts s)]
        (apply r-refer (symbol nm) (mapcat identity (select-keys opts [:only :exclude :rename]))))))
  nil)

(defn- r-alias [a target]
  (let [nsc (nsc-for (ev/current-ns))
        cur (vs.analyzer-scope/nsc-resolve-alias nsc (str a))]
    (when (and (string? cur) (not= cur (str target)))
      (throw (vs.core/prog-h-throwable "java.lang.IllegalStateException"
                                       (str "Alias " a " already exists in namespace " (ev/current-ns) ", aliasing " cur))))
    (vs.analyzer-scope/nsc-add-alias! nsc (str a) (str target))
    (rt-alias! (ev/current-ns) a target)
    nil))

(defn- r-in-ns [sym]
  (let [nm (str sym)] (nsc-for nm) (swap! ev/ctx assoc :ns nm) (symbol nm)))

(defn- r-resolve
  "Clojure's resolve in the session's namespace: nil when env binds sym; a session def its Var (the program's when the
   table holds it, else the REPL's mark); else ns-resolve in the session's namespace. MEASURED before
   (up1_compiler_macro_test, JVM Clojure 1.12.0 answers 7 and :defined): `Unable to resolve symbol: resolve in this
   context` — the runtime's resolve reads the runtime's current namespace, so the generated vocabulary leaves it out"
  [env s]
  (if (and env (contains? env s))
    nil
    (let [cur (ev/current-ns)
          qn (if (namespace s) (str s) (str cur "/" (name s)))]
      (cond
        (contains? @ev/globals qn) (let [pv (ev/program-var-any qn)] (if (nil? pv) (ev/var-mark qn) pv))
        :else
        ;; never a throw: a session namespace the runtime does not know (find-ns nil) resolves nothing. MEASURED before
        ;; (the cohost boot, vanilla through cohost.boot/eval-str): `No namespace: cohost.string found`
        (let [r (let [n (find-ns (symbol cur))]
                  (if (nil? n) nil (let [x (vs.core/rt-try-any (fn [] (ns-resolve n s)))]
                                     (if (or (vs.core/rt-thrown? x) (vs.core/rt-trip? x)) nil x))))]
          ;; a name the session's analyzer interned with no def run yet — a macro template's def, interned when the
          ;; defmacro was analyzed (syntax-quote, UP1 c0174; JVM Clojure 1.12.0 answers :defined): its var, unbound
          (if (and (nil? r) (or (nil? (namespace s)) (= (namespace s) cur))
                   (vs.analyzer-scope/nsc-defs-has? (nsc-for cur) (name s)))
            (ev/var-mark (str cur "/" (name s)))
            r))))))

(defn- source-dir
  "\".\" when the launcher preopened the program's SOURCE directory (VS_REPL_SOURCE is set: vs-wasm-leg repl_source_args), else
   nil. The runtime opens a relative path against every preopen in order, the source directory's first, so a relative root
   or path reaches the program's own directory wherever `vs run` / `vs test` runs the program from (L11 C14, C18)"
  []
  (let [d (System/getenv "VS_REPL_SOURCE")]
    (if (or (nil? d) (= "" d)) nil ".")))

(defn- r-load-file [path]
  (let [t (try-slurp path)]    ;; a relative path reaches the program's source directory first: the launcher's preopen order
    (if (string? t)
      (let [rs (eval-text t nil true) bad (some (fn [r] (when (:error r) r)) rs)]
        (if bad (throw (ex-info (str "Error loading " path ": " (:error bad)) {})) (:value (last rs))))
      (throw (ex-info (str "load-file: cannot read " path) {:path path})))))

;; ── runtime functions whose VALUE dispatch is measured to differ from a direct call ────────────────────────
;; Called through the vocabulary's function value, `(/ 10 0)` traps (an integer divide: the instance ends) where
;; the compiled call answers Infinity; `assoc` above 3 arguments throws "Wrong number of args"; `(apply max …)`
;; traps (vs/repl/REPL-DECISIONS.md §1.4). Each wrapper is a compiled closure making the DIRECT call, and a zero
;; divisor of an integer quotient is Clojure's ArithmeticException rather than a trap. Since UP1 A2 a user namespace's
;; `/ quot rem mod max min` compile to the numeric tower's rows (vs.core/num-div …, the vocabulary's num rows), which
;; throw Clojure's ArithmeticException themselves — MEASURED: (quot 1 0) answers "Divide by zero" with no data map —
;; so these serve an input evaluated in one of the language's namespaces. This file is a user namespace (Clojure's
;; model), so r-div spells the language's division, a double, as (/ (double x) y).
(defn- div0 [] (throw (ex-info "Divide by zero" {:vs.repl/arithmetic :divide-by-zero})))
(defn- r-div
  ([x] (/ 1.0 x))
  ([x y] (/ (double x) y))
  ([x y & more] (reduce (fn [a b] (/ (double a) b)) (/ (double x) y) more)))
(defn- r-quot [x y] (if (= 0 y) (div0) (quot x y)))
(defn- r-rem [x y] (if (= 0 y) (div0) (rem x y)))
(defn- r-mod [x y] (if (= 0 y) (div0) (mod x y)))
(defn- r-max ([x] x) ([x y] (if (> x y) x y)) ([x y & more] (reduce (fn [a b] (if (> a b) a b)) (if (> x y) x y) more)))
(defn- r-min ([x] x) ([x y] (if (< x y) x y)) ([x y & more] (reduce (fn [a b] (if (< a b) a b)) (if (< x y) x y) more)))
(defn- r-assoc
  ([m k v] (assoc m k v))
  ([m k v & kvs] (loop [m (assoc m k v) kvs kvs] (if (next kvs) (recur (assoc m (first kvs) (second kvs)) (nnext kvs)) m))))

(declare -overrides runtime-compiler)

(declare install-deltas!)

;; a Java class the program carries no file of, named by a static member (`clojure.lang.RT/count`): its shim is a source
;; file of the language's tree, <vsroot>/src/clojure/lang/RT.vs, which registers the class as it loads. true when it was
;; loaded. MEASURED before (2026-12-25, fdeb927f7de, `vs -e`): `(clojure.lang.RT/count [1 2])` answered "Unable to
;; resolve symbol: clojure.lang.RT/count"
;; Asked once a class, and only for a name nothing else answers: the program may carry part of a class (its link keeps the
;; members its own code calls), and the file's defs then answer for all of it in this session.
(def ^:private class-tried (atom #{}))
(defn- load-class-file! [nm]
  (let [nm (if (str/includes? nm ".") nm (str "java.lang." nm))]
    (if (or (contains? @class-tried nm) (contains? @loaded nm))
      false
      (do (swap! class-tried conj nm)
          (if (nil? (find-source nm)) false (do (load-ns! nm) true))))))

;; a protocol method's call (macros.vs defprotocol: `(vs.core/rt-ptc-call1 "<ns>/<P>--vs-t-<m>" this)`) names its table by
;; the table's var, which the runtime's row reads from the program's registry; a protocol defined here has its table in the
;; session's. MEASURED before (2026-12-25, 17fd16e38b2, session_test): `(defprotocol P (m [x])) (extend-protocol P String
;; (m [s] s)) (m "x")` threw NullPointerException; at fdeb927f7de the row was unresolved
(defn- ptab-fn [nm x]
  (let [t (get @ev/globals nm)]
    (if (nil? t) (vs.core/rt-ptc-fn nm x) (vs.core/rt-ptab-fn t x))))

;; defmulti's row (macros.vs -defmulti-def): the var it is handed is the session's mark, a symbol, which the runtime's row
;; reads as a Var. A var already holding a multimethod keeps it, as defonce does; else a new one, made over a Var of the
;; runtime's with no root. MEASURED before (2026-12-25, 17fd16e38b2, session_test): `(defmulti area :k)` trapped in
;; prog-h-defmulti-kwr's rt-var-flags, which ends the instance; at fdeb927f7de the row was unresolved
(defn- r-defmulti [v nm d dflt h & kr]
  (let [cur (if (ev/var-mark? v) (get @ev/globals (ev/var-mark-name v)) nil)
        fresh (vs.core/rt-var-of " vs-repl-defmulti")]
    (cond (vs.core/rt-mfn? cur) cur
          (nil? kr) (vs.core/prog-h-defmulti fresh nm d dflt h)
          :else (vs.core/prog-h-defmulti-kwr fresh nm d dflt h (first kr)))))

;; `(C. arg…)`: the class's file is loaded first when no class of that name has a constructor yet
(defn- r-construct [c & args]
  (when (and (string? c) (nil? (get (vs.interop/class-info c) :ctor))) (load-class-file! c))
  (vs.interop/construct* c args))

(defn install!
  "the vocabulary the evaluator calls through: the runtime's functions, then the REPL's own over them; and the runtime
   compiler vs.core's eval family calls (UP1 C2, below); then the records release's deltas (install-deltas!)"
  [cp]
  (reset! classpath (vec cp))
  (reset! ev/vocab (merge vocab/fns (-overrides)))
  ;; a call site compiles to a single-arity wrapper only for names the REPL does not override
  (reset! ev/vocab-arity (reduce (fn [m k] (dissoc m k)) vocab/by-arity (keys (-overrides))))
  (vs.core/rt-var-set! " vs-repl" runtime-compiler)
  (reset! ev/class-loader load-class-file!)
  (install-deltas!)
  nil)

(defn- launch-property
  "a Java property the command line gave this REPL (`vs -J-Dk=v`: VS_JAVA_PROPS, one `k=v` a line, a later one winning,
   as java.lang.System reads it in a run), else `d`"
  [k d]
  (reduce (fn [r l] (let [i (str/index-of l "=")]
                      (cond (nil? i) (if (= l k) "" r) (= k (subs l 0 i)) (subs l (inc i)) :else r)))
          d (str/split-lines (or (System/getenv "VS_JAVA_PROPS") ""))))

;; (doubles x), (floats x): casts to double[] and float[], as Clojure's are
(defn- array-cast [cls x]
  (if (or (nil? x) (= cls (vs.interop/class-name-of x)))
    x
    (throw (vs.core/prog-h-throwable "java.lang.ClassCastException" (str "class " (vs.interop/class-name-of x) " cannot be cast to class " cls)))))

(defn- r-to-array-2d [coll]
  (if (coll? coll)
    (to-array (mapv to-array coll))
    (throw (vs.core/prog-h-throwable "java.lang.ClassCastException" (str "class " (vs.interop/class-name-of coll) " cannot be cast to class java.util.Collection")))))

(defn- r-pmap
  "pmap where it stands as a value: a call of it is VS's macro"
  ([f coll] (thread-pmap f coll))
  ([f coll & colls] (thread-pmap (fn [xs] (ev/invoke f xs)) (apply map vector coll colls))))

(defn- -overrides
  "the REPL's own functions over the runtime's: output capture, namespaces, require, the measured value-dispatch
   divergences above"
  []
  {"/" r-div "quot" r-quot "rem" r-rem "mod" r-mod "max" r-max "min" r-min "assoc" r-assoc
   "println" r-println "print" r-print "prn" r-prn "pr" r-pr "newline" r-newline "printf" r-printf "time*" r-time*
   "pr-str" r-pr-str "prn-str" r-prn-str "print-str" r-print-str "println-str" r-println-str
   "read-string" r-read-string "require" r-require "in-ns" r-in-ns "load-file" r-load-file
   "resolve" (fn ([s] (r-resolve nil s)) ([env s] (r-resolve env s)))
   ;; the analyzer's String .indexOf / .lastIndexOf arm (IDXOF, analyzer.vs, 2026-11-15) tests its receiver with the
   ;; string? ROW, vs.core/prog--string?--1, which src/repl/gen-vocab.py's tables do not list. MEASURED before (CP17,
   ;; hi_repl_methods_test): `(.indexOf "abc" "b")` threw `Unable to resolve symbol: vs.core/prog--string?--1`
   "prog--string?--1" (fn [x] (string? x))
   ;; names a compiled program has and the generator's tables do not. MEASURED before (2027-01-01, each public name of
   ;; clojure.core 1.12.1 asked of a program's REPL): `default-data-readers`, `Inst`, `doubles`, `floats`, `to-array-2d`,
   ;; `iteration`, `*compiler-options*`, `*fn-loader*` and `(partial pmap inc)` were "Unable to resolve symbol"
   "default-data-readers-map" (fn [] (vs.core/default-data-readers-map)) "inst-protocol" (fn [] (vs.core/inst-protocol))
   "doubles" (fn [xs] (array-cast "[D" xs)) "floats" (fn [xs] (array-cast "[F" xs)) "to-array-2d" r-to-array-2d
   "iteration" core-rest/iteration "pmap" r-pmap "*compiler-options*" nil "*fn-loader*" nil
   ;; ONE REGISTRY (vs-cohost unit 1): the program's own namespace reads and interns, now that the session's namespaces
   ;; and defs are in the program's table — names src/repl/gen-vocab.py leaves out as "the REPL provides its own"
   "find-ns" (fn [a] (find-ns a)) "intern" (fn ([a b] (intern a b)) ([a b c] (intern a b c)))
   "ns-publics" (fn [a] (ns-publics a)) "all-ns" (fn [] (all-ns))
   "refer" r-refer "use" r-use "alias" r-alias "clojure.core/refer" r-refer "clojure.core/use" r-use
   "clojure.core/alias" r-alias
   ;; `binding`'s expansion (vs.repl.eval: per-evaluation frames; OUTPUT-CONTROL.md §7)
   "push-thread-bindings" ev/push-bindings! "pop-thread-bindings" ev/pop-bindings!
   ;; `lazy-seq`'s expansion, `(lazy-seq* (fn* [] body))` (macros.vs lazy-seq-core): the runtime's delayed-sequence
   ;; carrier (core.vs), which the generated vocabulary leaves out as an internal name — its thunk is the
   ;; interpreted fn, run once when the seq is first read (OUTPUT-CONTROL.md §11)
   "lazy-seq*" (fn [thunk] (lazy-seq* thunk))
   "clojure.core/println" r-println "clojure.core/require" r-require
   ;; no JVM: every system property is absent (editors probe java.version — Calva's interrupt
   ;; does, vs/repl/REPL-DECISIONS.md E13); the environment is the host's
   ;; a var (vs.repl.eval var-mark): @#'x and (var-get #'x) read it, var? knows it
   "deref" (fn ([x] (if (ev/var-mark? x) (ev/resolve-var (ev/var-mark-name x)) (deref x)))
               ([x ms v] (deref x ms v)))
   ;; ONE REGISTRY (vs-cohost unit 1): `(var x)` of a def the program's table holds is the program's Var
   ;; (vs.repl.eval program-var) — every var verb below takes a mark as the REPL's, anything else as the runtime's
   "var-get" (fn [x] (if (ev/var-mark? x) (ev/resolve-var (ev/var-mark-name x)) (var-get x)))
   "var?" (fn [x] (if (ev/var-mark? x) true (var? x)))
   ;; `(set! v x)` of a var is (var-set (var v) x) (analyzer.vs, UP1 A5): a setting's set!, else the session's value
   "var-set" (fn [v x] (if (ev/var-mark? v) (ev/set-var-mark! v x) (var-set v x)))
   ;; a var's metadata, root and bindings (UP1 A5 — vs.repl.eval var-mark-meta …): the REPL's own over its vars, the
   ;; runtime's over anything else
   "meta" (fn [x] (if (ev/var-mark? x) (ev/var-mark-meta x) (meta x)))
   "reset-meta!" (fn [r m] (if (ev/var-mark? r) (ev/reset-var-mark-meta! r m) (reset-meta! r m)))
   "alter-meta!" (fn [r f & args]
                   (if (ev/var-mark? r)
                     (ev/reset-var-mark-meta! r (ev/invoke f (vec (cons (ev/var-mark-meta r) args))))
                     (reset-meta! r (ev/invoke f (vec (cons (meta r) args))))))
   "bound?" (fn [& vs] (loop [xs vs] (cond (empty? xs) true
                                           (if (ev/var-mark? (first xs)) (ev/var-mark-bound? (first xs)) (bound? (first xs)))
                                           (recur (rest xs))
                                           :else false)))
   "thread-bound?" (fn [& vs] (loop [xs vs]
                                (cond (empty? xs) true
                                      (if (ev/var-mark? (first xs)) (ev/var-mark-thread-bound? (first xs)) (thread-bound? (first xs)))
                                      (recur (rest xs))
                                      :else false)))
   "alter-var-root" (fn [v f & args]
                      (if (ev/var-mark? v)
                        (ev/set-var-mark-root! v (ev/invoke f (vec (cons (ev/var-mark-root v) args))))
                        (alter-var-root v (fn [r] (ev/invoke f (vec (cons r args)))))))
   ;; a mark's root is the REPL's (with-redefs-var-marks); any other key — the program's own Var, which `(var x)` of a
   ;; def the program holds answers (vs.repl.eval var-row-value) — has its root replaced by the runtime's
   ;; with-redefs-fn. A key is never read as a mark by its printed name: that set globals["ns/x"] and put back nil,
   ;; shadowing the program's def (lookup-key reads globals first; docs/type-system/U4-capabilities.md §3.1)
   "with-redefs-fn" (fn [m f]
                      (let [vm (reduce (fn [a e] (if (ev/var-mark? (key e)) a (assoc a (key e) (val e)))) {} m)
                            mm (reduce (fn [a e] (if (ev/var-mark? (key e)) (assoc a (key e) (val e)) a)) {} m)]
                        (if (empty? vm)
                          (ev/with-redefs-var-marks mm f)
                          (with-redefs-fn vm (fn [] (ev/with-redefs-var-marks mm f))))))
   "get-thread-bindings" (fn [] (ev/var-mark-bindings))
   "with-bindings*" (fn [m f & args] (ev/push-bindings! m) (try (ev/invoke f (vec args)) (finally (ev/pop-bindings!))))
   "System/getProperty" (fn ([k] (launch-property k nil)) ([k d] (launch-property k d)))
   "System/getenv" (fn ([] {}) ([k] (System/getenv k)))
   ;; the kernel's System / Thread rows (program_runtime.vs prog:System/…). MEASURED before (2026-12-25, fdeb927f7de,
   ;; `vs -e`): `(System/nanoTime)` answered "Unable to resolve symbol: System/nanoTime"
   "System/nanoTime" (fn [] (System/nanoTime)) "System/exit" (fn [c] (System/exit c)) "Thread/sleep" (fn [ms] (Thread/sleep ms))
   "vs.interop/construct" r-construct
   "prog-h-defmulti" r-defmulti "prog-h-defmulti-kwr" r-defmulti
   "rt-ptc-fn" ptab-fn "rt-ptc-call1" (fn [nm x] ((ptab-fn nm x) x)) "rt-ptc-call2" (fn [nm x a] ((ptab-fn nm x) x a))
   "rt-ptc-call3" (fn [nm x a b] ((ptab-fn nm x) x a b))
   ;; a declare keeps its var's value, nil where there is none; the var is the session's mark, which the runtime's row
   ;; cannot read. MEASURED before (2026-12-25, 30ac5da92f1): (declare a) "Unable to resolve symbol: vs.core/rt-var-root",
   ;; the reason 6 of usermanager's 97 namespaces did not load
   "rt-var-root" (fn [v] (if (ev/var-mark? v) (get @ev/globals (ev/var-mark-name v)) (vs.core/rt-var-root v)))})

;; ── doc metadata: captured from the defining form ───────────────────────────────────────────────────────────

(defn- head-name [v] (if (and (seq? v) (symbol? (first v))) (name (first v)) nil))

;; ── loading a file: its top-level defs exist before its first form runs ─────────────────────────────────────
;; VS compiles a file whole, so a form may name a def that comes later in the file (vs/src/vs/term/lineedit.vs calls
;; `join` 55 lines before defining it). Loading a file (require, load-file, nREPL load-file) registers every
;; top-level def name with its namespace first; the file's own `ns` form keeps them (pending-defs).

(def pending-defs (atom {}))   ;; ns name -> names a file being loaded defines
(def -def-heads #{"def" "defn" "defn-" "defonce" "defmacro" "declare" "defmulti"})

(defn- predeclare!
  "registers the top-level def names of a file's forms with their namespaces"
  [forms]
  (loop [i 0 nm (ev/current-ns)]
    (when (< i (count forms))
      ;; a form is converted whole, and form-val reads ::alias/k against the run-time namespace's aliases — which a
      ;; file's ns form writes only when it runs, after this scan. A form that cannot be converted yet is not
      ;; predeclared (Clojure has no forward reference at all); eval-form converts it after the ns form has run.
      ;; MEASURED before (cohost boot, 2026-12-04): `(require 'cohost.shim)`, whose ns form has [cohost.io :as io] and
      ;; whose body has `::io/file`, refused "Invalid token: ::io/file" before its first form ran
      (let [r (vs.core/rt-try-any (fn [] (ev/form-val (nth forms i))))
            v (if (or (vs.core/rt-thrown? r) (vs.core/rt-trip? r)) nil r)
            h (head-name v)]
        (cond
          (and (= h "ns") (symbol? (second v))) (recur (inc i) (str (second v)))
          (and h (contains? -def-heads h) (symbol? (second v)))
          (let [d (name (second v))]
            (swap! pending-defs update nm (fn [ds] (conj (or ds []) d)))
            (vs.analyzer-scope/nsc-add-def! (nsc-for nm) d)
            (recur (inc i) nm))
          :else (recur (inc i) nm))))))

(def ^:private meta-heads #{"def" "defn" "defn-" "defmacro" "defonce"})   ;; built once at load, not per form

(defn- capture-meta!
  "records the doc and arglists a def / defn / defmacro form carries, under ns/name"
  [v]
  (let [h (head-name v)]
    (when (and h (contains? meta-heads h) (symbol? (second v)))
      (let [qn (str (ev/current-ns) "/" (name (second v)))
            more (drop 2 v)
            doc (if (and (string? (first more)) (or (= h "def") (next more))) (first more) nil)
            more (if doc (rest more) more)
            more (if (map? (first more)) (rest more) more)
            arglists (cond (= h "def") nil
                           (vector? (first more)) [(first more)]
                           :else (vec (keep (fn [a] (when (and (seq? a) (vector? (first a))) (first a))) more)))
            ;; as clojure.core's sigs gives them: a leading &form &env (a macro's implicit params) elided (UP1 A5)
            arglists (if arglists
                       (mapv (fn [a] (if (and (> (count a) 1) (= '&form (first a))) (subvec a 2) a)) arglists)
                       arglists)]
        (swap! ev/var-meta assoc qn {:doc doc :arglists arglists :ns (ev/current-ns) :name (name (second v))})))))

(defn- unroot-declared!
  "a declare's vars have no root (Clojure's declare leaves a var unbound), so a later defonce defines them (UP1 D1,
   vs.repl.eval rooted). A declare is `(def name)` to the evaluator; only its form says it is one"
  [v]
  (when (= (head-name v) "declare")
    (doseq [s (rest v)] (when (symbol? s) (ev/unroot! (str (ev/current-ns) "/" (name s)))))))

(defn doc-text
  "the doc a name shows, or nil when the name is unknown"
  [nm]
  (let [cur (ev/current-ns)
        sp (ev/split-name nm)
        nsp (nth sp 0)
        base (nth sp 1)
        nsc (nsc-for cur)
        full (if nsp (let [a (vs.analyzer-scope/nsc-resolve-alias nsc nsp)] (if (string? a) a nsp)) nil)
        rf (if nsp nil (vs.analyzer-scope/nsc-resolve-refer-var nsc nm))
        cands (if nsp [(str full "/" base)] [(str cur "/" nm) (if (string? rf) rf "") (str "user/" nm)])
        metas @ev/var-meta
        qn (some (fn [k] (if (contains? metas k) k nil)) cands)]
    (if qn
      (let [m (get metas qn)]
        (str "-------------------------\n" qn "\n"
             (if (seq (:arglists m)) (str (pr-str (apply list (:arglists m))) "\n") "")
             (if (string? (:doc m)) (str "  " (:doc m) "\n") "  (no docstring)\n")))
      (let [r (ev/resolve-name nm)]
        (if r
          (if (contains? @ev/vocab base)
            (str "-------------------------\n" (if (str/includes? base "/") base (str "clojure.core/" base)) "\n"
                 (let [al (get vocab/arglists base)] (if al (str al "\n") ""))
                 "  a runtime function (the artifact carries no docstring)\n")
            (str "-------------------------\n" nm "\n  (no docstring)\n"))
          nil)))))

;; ── evaluating ──────────────────────────────────────────────────────────────────────────────────────────────

(defn- unported-what
  "the form name in the analyzer's not-handled refusal, else nil. Two wordings: analyzer.vs vs-unported-throw's
   `vs-analyze: unsupported form <name> (the analyzer has no rule for this form yet)` and the older `vs-analyze: unported
   form <name>`. MEASURED (D72, pair c0ed2a39 and 756da5f9): reading only the older wording, `(let [a])` printed the raw
   refusal, `Syntax error compiling: vs-analyze: unsupported form let (the analyzer has no rule for this form yet)`."
  [s]
  (when (string? s)
    (let [p "vs-analyze: unsupported form " sfx " (the analyzer has no rule for this form yet)" p0 "vs-analyze: unported form "
          w (cond (and (str/starts-with? s p) (str/ends-with? s sfx)) (subs s (count p) (- (count s) (count sfx)))
                  (str/starts-with? s p0) (subs s (count p0))
                  :else nil)]
      (when (and (string? w) (seq w) (not (str/includes? w " "))) w))))

(def ^:private special-heads #{"let" "fn" "if" "def" "loop" "do" "quote" "try" "letfn" "recur" "throw" "var" "set!" "new"})

(defn- refusal-text
  "a refusal of the form named `what`: a special form's own head is malformed input; any other head is a symbol the
   analyzer could not resolve"
  [what]
  (if (contains? special-heads what)
    (str "Syntax error compiling: malformed " what " form")
    (str "Syntax error compiling: Unable to resolve symbol: " what " in this context")))

(defn- own-data?
  "whether a failure's ex-data is its own, printed with it and kept as a compile failure's cause: not the analyzer's
   compile error (its data {:type :reader-exception}, its message alone) nor the REPL's resolution, arity and output marks"
  [stage data]
  (and (map? data) (seq data) (not (:vs.repl/unresolved data)) (not (:vs.repl/arity data))
       (not (:vs.repl/output-limit data)) (not (and (= stage :analyze) (= data {:type :reader-exception})))))

(defn- err-text
  "the printed form of a caught failure: a trip (a name) or a thrown value"
  [stage r]
  (let [v (vs.core/rt-thrown-value r)
        frames (ev/frames)
        tr (if (seq frames) (apply str (map (fn [f] (str "\n    at " f)) frames)) "")]
    (if (vs.core/rt-trip? r)
      (let [v (str v) what (when (= stage :analyze) (unported-what v))]
        (if what
          (refusal-text what)
          (str (if (= stage :analyze) "Syntax error compiling: " "Execution error: ") v tr)))
      (let [msg (ex-message v) data (ex-data v) what (when (= stage :analyze) (unported-what msg))]
        (if what
          (refusal-text what)
        (str (if (= stage :analyze) "Syntax error compiling: " "Execution error: ")
             (if (string? msg) msg (printed v))
             ;; ex-data through the bounded printer: `(ex-info "x" {:s (range)})` must not hang the error path. The
             ;; analyzer's own compile error (vs.analyzer/vs-compile-error!: the reader's error ctor, so its data is
             ;; {:type :reader-exception} and no position) is Clojure's CompilerException cause, its message alone —
             ;; MEASURED before (Branch A's at-form refusal): (eval 'undefined-xyz)'s cause read "Unable to resolve
             ;; symbol: undefined-xyz in this context\n{:type :reader-exception}" (pkt_c2_eval_repl_test)
             (if (own-data? stage data)
               (str "\n" (printed data))
               "")
             tr))))))

(defn- caught? [r] (or (vs.core/rt-thrown? r) (vs.core/rt-trip? r)))

;; the analyzer's options: nil — the compile driver's `allowUnresolved` object (boot.wat `$dopts0`) cannot be built
;; from a user program (`(.-allowUnresolved (js-obj …))` reads nil, measured), so an unknown symbol is the
;; analyzer's error, reworded by `err-text`; the session vars are pre-registered defs (`nsc-for`)
(def -analyze-opts nil)

(defn- set-result! [v]
  (swap! ev/ctx (fn [c] (assoc c :*3 (:*2 c) :*2 (:*1 c) :*1 v))))

(defn- eval-ns-form! [f v]
  (let [c (vs.analyzer-scope/parse-ns-form f)
        nm (str (second v))
        ;; a namespace that exists keeps its vars, as Clojure's `ns` on a loaded namespace does: an editor's eval of
        ;; the form at point is the file's ns form, then the form (vs.src-api eval-text), and the form names defs an
        ;; earlier load made — the new context knows them as the old one did
        p (str nm "/")
        had (keep (fn [k] (when (str/starts-with? k p) (subs k (count p)))) (keys @ev/globals))]
    (doseq [o (concat (ev/all-own-names) (get @pending-defs nm) had)] (vs.analyzer-scope/nsc-add-def! c o))
    (refer-more-core! c)
    (swap! namespaces assoc nm c)
    (vs.analyzer-scope/nsc-register! c)
    (vs.core/prog-h-ns-create! nm)          ;; ONE REGISTRY (vs-cohost unit 1): see nsc-for
    (swap! ev/ctx assoc :ns nm)
    ;; the namespace is loaded now — Clojure's `ns` adds it to *loaded-libs* — so a later `(require 'nm)` finds it
    ;; instead of searching the classpath (UP1 C2: `(load-string "(ns a) (def x 5) (ns b (:require [a])) a/x")`
    ;; answers 5, c2336)
    (swap! loaded conj nm)
    (doseq [clause (drop 2 v)]
      ;; each spec as a top-level require takes it (require-one): loaded, and its :as / :refer written to the run-time
      ;; namespace too, where the session's form-val reads ::alias/k as it converts each later form (core.vs
      ;; prog-h-rd-kw). MEASURED before (cohost REPL, 2026-12-04): a file `(ns a5 (:require [a1 :as q])) (def x ::q/k)`
      ;; refused "Invalid token: ::q/k", and `(ns-aliases 'a7)` after `(ns a7 (:require [clojure.string :as s]))` had no s
      (when (and (seq? clause) (= :require (first clause)))
        (doseq [spec (rest clause)]
          (require-one spec)))
      ;; :use — each spec's namespace loaded and its run-time interns referred, :only / :exclude honored, as the
      ;; compiled ns form's (vs.core/prog-h-use!, analyzer.vs ns-use-op-form; c2327 c2328)
      (when (and (seq? clause) (= :use (first clause)))
        (doseq [spec (rest clause)]
          (let [[tn opts] (spec-parts spec)
                names (fn [k] (str/join " " (map str (get opts k))))]
            (load-ns! tn)
            (when-not (= tn "clojure.core") (vs.core/prog-h-use! nm tn (names :only) (names :exclude)))))))
    nil))

(defn- failed
  "the result of a caught failure; :abort when it is the output limit's (nREPL names it vs.repl/OutputLimit)"
  [stage r]
  (let [e (vs.core/rt-thrown-value r)
        res {:error (err-text stage r) :exception e}]
    (swap! ev/ctx assoc :*e e)
    (if (and (vs.core/rt-thrown? r) (ev/output-limit-abort? e)) (assoc res :abort true) res)))

(declare read-forms form-text)

(defn eval-form
  "one reader form -> a result map"
  [f]
  (ev/reset-frames!)
  ;; the conversion reads ::alias/k (ev/form-val): an alias the namespace does not have is Clojure's reader error,
  ;; this form's result. MEASURED before (cohost boot module, 2026-12-04): `::s/k` typed at the attached REPL with no s
  ;; alias tripped the whole program, `RUN-TRIP form 2 throw #error {:cause "Invalid token: ::s/k" …}`
  (let [cv (vs.core/rt-try-any (fn [] (ev/form-val f)))
        bad (caught? cv)
        v (if bad nil cv)
        h (head-name v)
        res (cond
              bad
              (let [e (vs.core/rt-thrown-value cv) m (if (vs.core/rt-trip? cv) nil (ex-message e))]
                {:error (str "Syntax error reading source: " (if (string? m) m (str e))) :read-error true :exception e})
              ;; a top-level (do …): its forms one by one, as Clojure's Compiler.eval (eval1, below) — the first
              ;; failure is the result
              (= h "do")
              (loop [xs (rest v) r {:value nil :printed "nil"}]
                (if (seq xs)
                  (let [r2 (eval-form (nth (read-forms (form-text (first xs))) 0))]
                    (if (:error r2) r2 (recur (rest xs) r2)))
                  r))
              (= h "ns")
              (let [r (vs.core/rt-try-any (fn [] (eval-ns-form! f v)))]
                (if (caught? r) (failed :eval r) {:value nil :printed "nil"}))
              (and (= h "doc") (symbol? (second v)))
              (let [r (vs.core/rt-try-any
                        (fn [] (out! (or (doc-text (str (second v))) (str "no doc for " (second v) "\n")))))]
                (if (caught? r) (failed :eval r) {:value nil :printed "nil"}))
              :else
              (let [node (vs.core/rt-try-any
                           (fn [] (vs.analyzer/vs-analyze f (vs.analyzer-scope/sc-new) (nsc-for (ev/current-ns)) -analyze-opts)))]
                (if (caught? node)
                  (failed :analyze node)
                  (let [r (vs.core/rt-try-any (fn [] (ev/ev node)))]
                    (if (caught? r)
                      (failed :eval r)
                      (do (capture-meta! v)
                          (unroot-declared! v)
                          (set-result! r)
                          ;; printing realizes a lazy value, whose elements may print — and be stopped — or throw
                          (let [p (vs.core/rt-try-any (fn [] (printed r)))]
                            (if (caught? p) (failed :eval p) {:value r :printed p}))))))))]
    ;; the form is done: its abort, if any, has unwound — a later form that prints is stopped anew
    (reset! out-stop? false)
    res))

(defn eval-text
  "every form of text, in order, in the current context -> results; `on-result` sees each result as it is made;
   file? loads text as a file (its top-level defs declared first)"
  ([text] (eval-text text nil false))
  ([text on-result] (eval-text text on-result false))
  ([text on-result file?]
   ;; a session map carrying :no-check (the -e snapshot, toolchain/eval-any.vs) skips the REPL's own syntax check: the
   ;; compiler's reader below refuses what it cannot read, as the compiled -e route (which never runs this check) does.
   ;; MEASURED before (callgrind, `vs -e '(+ 1 2 7)'` in the native snapshot, 2026-12-02): 3.66M of 25.5M instructions
   (let [why (when-not (:no-check @ev/ctx) (rd/check text))
         emit (fn [r] (when on-result (on-result r)) r)]
     (if why
       [(emit {:error (str "Syntax error reading source: " why) :read-error true})]
       (let [forms (vs.core/rt-try-any (fn [] (vs.reader/read-string-all text nil)))]
         (if (caught? forms)
           [(emit {:error (str "Syntax error reading source: " (vs.core/rt-thrown-value forms)) :read-error true})]
           (do
             (when file? (predeclare! forms))
             (loop [i 0 out []]
               (if (< i (count forms))
                 (let [r (emit (eval-form (nth forms i)))
                       out (conj out r)]
                   ;; a file stops at its first error, as Clojure's load does. MEASURED before (2026-12-25): the forms
                   ;; after it ran, each failing on what the first had not defined
                   (if (and file? (:error r)) out (recur (inc i) out)))
                 out)))))))))

(defn eval-input
  "evaluates one input in session `s` (a map) with output to `out-fn` -> [session' results]; the input is journaled
   under session id `id`; `on-result` (optional) sees each form's result as it is made; file? loads it as a file"
  ([s id text out-fn] (eval-input s id text out-fn nil false))
  ([s id text out-fn on-result] (eval-input s id text out-fn on-result false))
  ([s id text out-fn on-result file?]
   ;; the output budget is the evaluation's: it starts empty and is gone with it
   (reset! ev/ctx (assoc s :out out-fn))
   (out-reset!)
   (ev/unwind-bindings!)
   (let [ns0 (ev/current-ns)
         rs (eval-text text on-result file?)
         ;; a binding the input left open (a hand-written push-thread-bindings) ends with the input
         _ (ev/unwind-bindings!)
         s2 (dissoc @ev/ctx :out)]
     (swap! journal conj {:session id :ns ns0 :text text :kind (if file? "file" "")})
     [s2 rs])))

;; ── THE RELEASE'S DELTAS IN THE EVALUATOR ────────────────────────────────────────────────────────────────────
;; John 2026-12-09, "Finish that": `vs -e` and the REPL answer with the records release's deltas, as THE SESSION does
;; (src/vs/main/build.vs delta-manifest). The evaluator is a whole program (toolchain/eval-any.vs, src/repl/repl.vs,
;; nrepl.vs): its core is compiled in and it takes no record module (eval-any.wasm exports 8 names, the pair 31,207).
;; So a delta reaches it as the REPL takes any redefinition: `vs hydrate` writes <cache>/vs/release/delta.forms
;; (toolchain/release.vs delta-forms) — every definition cut after the pair, as its source, under a header
;; `;; vs-delta <ns> <name> <kind> [a:<alias>=<lib> | r:<name>=<lib>]…` naming its namespace's aliases and refers —
;; and install! evaluates each one whose namespace the vocabulary serves (builtin-ns?: one a user's form can name;
;; another namespace's definitions reach no form here, and a require loads that namespace from its source, which is
;; the release's), before every snap point, so the -e and REPL snapshots hold them and a run compiles nothing
;; (vs.c keys both snapshots by delta.forms). Two passes: the second resolves a new definition another one names. A
;; definition evaluated replaces the vocabulary's entry (for vs.core / clojure.core also the bare name, which every
;; namespace resolves), which a call reads after the session's globals and before the program's own; a compiled
;; caller inside the program keeps the body it was compiled with, as a record loaded over the pair does (report §2n).
;; VS_RELEASE_DELTAS=0 turns it off. What did not evaluate is written to <cache>/vs/release/delta.evaluator.

(defn- delta-cache []
  (let [x (System/getenv "XDG_CACHE_HOME")]
    (str (if (and x (not= x "")) x (str (System/getenv "HOME") "/.cache")) "/vs/release")))

(defn- delta-blocks
  "delta.forms's text -> [[ns name kind [opts] text] …]"
  [t]
  (let [close (fn [acc cur] (if cur (conj acc (conj (pop cur) (str/join "\n" (peek cur)))) acc))]
    (loop [ls (str/split-lines t) cur nil acc []]
      (if (empty? ls)
        (close acc cur)
        (let [l (first ls)]
          (if (str/starts-with? l ";; vs-delta ")
            (let [ws (vec (remove (fn [w] (= w "")) (str/split (subs l 12) #" ")))]
              (recur (rest ls) [(nth ws 0 "") (nth ws 1 "") (nth ws 2 "") (subvec ws (min 3 (count ws))) []]
                     (close acc cur)))
            (recur (rest ls) (when cur (conj (pop cur) (conj (peek cur) l))) acc)))))))

(defn- delta-eval!
  "one block in a fresh context in its namespace -> true when every form evaluated"
  [[nsn nm kind opts text]]
  (reset! ev/ctx (assoc (new-session) :output-limit nil :no-check true :out (fn [_] nil)))
  (out-reset!)
  (ev/unwind-bindings!)
  (r-in-ns (symbol nsn))
  (doseq [o opts]
    (let [i (str/index-of o "=") k (subs o 0 2) a (subs o 2 i) lib (subs o (inc i))]
      (vs.core/rt-try-any
        (fn [] (if (= k "a:") (r-alias (symbol a) (symbol lib)) (r-refer (symbol lib) :only [(symbol a)]))))))
  (let [rs (eval-text text nil false)
        ok (not (some (fn [r] (:error r)) rs))]
    (ev/unwind-bindings!)
    (when (and ok (= kind "fn") (contains? @ev/globals nm))
      (let [v (get @ev/globals nm)
            base (subs nm (inc (or (str/last-index-of nm "/") -1)))
            core? (or (= nsn "vs.core") (= nsn "clojure.core"))
            ks (if core? [base (str "clojure.core/" base) (str "vs.core/" base)] [nm])]
        (swap! ev/vocab (fn [m] (reduce (fn [m k] (if (or core? (contains? m k)) (assoc m k v) m)) m ks)))
        (swap! ev/vocab-arity (fn [m] (reduce dissoc m ks)))))
    ok))

(defn install-deltas! []
  (when (not= "0" (System/getenv "VS_RELEASE_DELTAS"))
    (let [d (delta-cache) t (try-slurp (str d "/delta.forms"))]
      (when (and (string? t) (not= t ""))
        (let [saved @ev/ctx
              bs (filterv (fn [b] (builtin-ns? (nth b 0))) (delta-blocks t))
              _ (doseq [b bs] (delta-eval! b))
              bad (vec (remove delta-eval! bs))]
          (reset! ev/ctx saved)
          (out-reset!)
          (vs.core/rt-try-any
            (fn [] (spit (str d "/delta.evaluator")
                         (str (- (count bs) (count bad)) " of " (count bs) " delta definitions evaluated\n"
                              (apply str (map (fn [b] (str "NOT " (nth b 1) "\n")) bad))))))
          nil)))))

;; ── the runtime compiler: eval, load-string, load-file, macroexpand-1, macroexpand, in-ns (UP1 C2) ──────────
;; vs.core's eval family calls the " vs-repl" var (core.vs prog-h-repl; a key no program spells) with an op and its
;; argument. `install!` sets it to `runtime-compiler`, so in the REPL — and in a program compiled with it (`vs compile
;; --repl`, vs.repl.embed) — a form built at run time is read by the compiler's reader, analyzed by its analyzer and run
;; by this evaluator, in the running instance. A static artifact never sets the var: the same calls raise
;; UnsupportedOperationException (2026-10-06: static artifacts don't eval; REPL artifacts do).
;; As Clojure's: eval takes a data form; load-string and load-file evaluate every form of a text in order and answer
;; the last value, the namespace they began in current again afterwards (Compiler.load binds *ns*); an analysis
;; failure raises clojure.lang.Compiler$CompilerException with the failure as its cause, a program exception passes
;; through as it was thrown, and a trip stays a trip (rt-rethrow: a crash, never a raise).
;; macroexpand-1 gives defmacro and defn Clojure's documented expansion and metadata (defmacro-expansion, defn-named).

(def ^:private -const-seq (atom 0))

(defn- const-ref
  "a value the reader cannot spell (a fn, an atom, a record, a sorted collection …) as the text of a symbol naming a
   REPL var bound to it — Clojure's compiler embeds such a value in the code it emits as a constant"
  [x]
  (let [k (str "vs.repl.const/k" (swap! -const-seq inc))]
    (swap! ev/globals assoc k x)
    k))

(declare form-text)

(defn- forms-text [xs] (str/join " " (map form-text xs)))

;; a record or a throwable is a map carrying its class name under :vs-type (core.vs prog-h-throwable, defrecord)
(defn- typed-map? [x] (string? (get x :vs-type)))

(defn form-text
  "the data form x as source text the compiler's reader reads back as x: a seq is a call, a vector, map or set a literal
   of its elements' forms, nil, a boolean, a number, a string, a keyword, a symbol or a char its printed text, any
   other value — a fn, an atom, a regex, a record, a sorted collection … — a constant (const-ref), the value itself"
  [x]
  (let [t (cond
            (or (nil? x) (true? x) (false? x) (number? x) (string? x) (keyword? x) (symbol? x) (char? x)) (pr-str x)
            (seq? x) (str "(" (forms-text x) ")")
            (vector? x) (str "[" (forms-text x) "]")
            (and (map? x) (not (typed-map? x)) (not (sorted? x)))
            (str "{" (str/join " " (map (fn [e] (str (form-text (key e)) " " (form-text (val e)))) x)) "}")
            (and (set? x) (not (sorted? x))) (str "#{" (forms-text x) "}")
            :else nil)]
    (if (nil? t)
      (const-ref x)
      ;; a symbol's or collection's metadata rides as reader metadata, so the reader hands the compiler x as it was
      ;; (Clojure's eval keeps it: the form is data to the end). MEASURED before (vs-cohost, 2026-11-07): the codemod
      ;; marks a host alias `^{:cohost/host true} clojure.core/nth`; stripped here, the macro output's second pass
      ;; restocked it to cohost.core/nth — the stock nth calling itself until the stack was gone
      (let [m (if (or (symbol? x) (seq? x) (vector? x) (map? x) (set? x)) (meta x) nil)]
        (if (and m (not (empty? m))) (str "^" (form-text m) " " t) t)))))

(defn- compiler-exception
  "Clojure's CompilerException for an analysis failure r: the REPL's text its message; its cause the value thrown when
   that carries data of its own (own-data?: a macro's or a claim's ex-info, as Clojure's Compiler keeps the exception it
   wraps), else the failure's text without the phase. MEASURED before (2026-12-16, pair pmt4 8f583ced2c4e2f53): a
   `^:no-alloc` defn refused in an eval read its {:vs.cost/refused …} in the message alone, (ex-data (ex-cause e)) nil"
  [msg r]
  (let [p "Syntax error compiling: "
        v (if (vs.core/rt-thrown? r) (vs.core/rt-thrown-value r) nil)
        cause (if (and (some? v) (own-data? :analyze (ex-data v)))
                v
                (vs.core/prog-h-throwable "java.lang.RuntimeException" (if (str/starts-with? msg p) (subs msg (count p)) msg)))]
    (-> (vs.core/prog-h-throwable "clojure.lang.Compiler$CompilerException" msg)
        (assoc :data {:clojure.error/phase :compile-syntax-check})
        (assoc :cause cause))))

(defn- raise!
  "a caught failure, raised again in the program that asked"
  [stage r]
  (cond
    (= stage :analyze) (throw (compiler-exception (err-text :analyze r) r))
    (vs.core/rt-thrown? r) (vs.core/rt-rethrow r)
    :else (vs.core/rt-rethrow (vs.core/rt-thrown-value r))))

(defn- reader-exception [why] (vs.core/prog-h-throwable "clojure.lang.LispReader$ReaderException" why))

(defn- top-macro-fn
  "the fn of the user macro the data form x calls — its head resolves (r-resolve) to a Var whose metadata says :macro —
   else nil; the language's own macros (when, defn …) are the analyzer's, never expanded here"
  [x]
  (if (and (seq? x) (symbol? (first x)) (not (special-symbol? (first x))))
    (let [pv (vs.core/rt-try-any (fn [] (r-resolve nil (first x))))]
      (if (and pv (not (caught? pv)) (not (ev/var-mark? pv)) (var? pv) (get (meta pv) :macro))
        (let [g (var-get pv)] (if (fn? g) g nil))
        nil))
    nil))

(defn- eval1
  "one reader form in the current namespace -> its value, evaluated as eval-form evaluates one (the REPL's `ns`; the
   compiler's analyzer, then the evaluator), a failure raised"
  [f]
  (let [v (ev/form-val f)
        mf (if (= (head-name v) "ns") nil (top-macro-fn v))]   ;; the REPL's own `ns` (below) before any ns macro
    (cond
      ;; a top-level call of a user macro is expanded HERE, its value kept as data — a lazy part of it unrealized —
      ;; and evaluated as Clojure's Compiler.eval evaluates `(macroexpand form)`: a (do …) one form at a time, each
      ;; read (form-text realizes it) only when its turn comes, so a def earlier in the expansion is in effect when a
      ;; later form's lazy part runs. MEASURED before (c0174, JVM Clojure 1.12.0 :defined; with `~(…)` in place of
      ;; `~@(map …)` the JVM answers :undefined too, scratchpad twice.clj): the analyzer printed the whole expansion at
      ;; the macro's return, so the template's `(resolve 'sq-lz-w)` ran before the def — :undefined
      mf
      (let [r (let [x (vs.core/rt-try-any (fn [] (apply mf v nil (rest v))))]   ;; a throwing expansion: Clojure's
                (if (caught? x) (raise! :analyze x) x))]                               ;; CompilerException
        (if (and (seq? r) (= (head-name r) "do"))
          (loop [xs (rest r) out nil]
            (if (seq xs) (recur (rest xs) (eval1 (nth (read-forms (form-text (first xs))) 0))) out))
          (eval1 (nth (read-forms (form-text r)) 0))))
      ;; a top-level (do …) is its forms evaluated one by one (Clojure's Compiler.eval), so a require or a defmacro
      ;; in it is in effect for the forms after it. MEASURED before (up1_compiler_macro_test, JVM Clojure 1.12.0 answers
      ;; "A" "A" 7 :defined [true true]): the do analyzed whole — `No such namespace: st9`, and a macro called in the
      ;; do that defines it compiled as a call, `Syntax error`
      (= (head-name v) "do")
      (loop [xs (rest v) r nil]
        (if (seq xs) (recur (rest xs) (eval1 (nth (read-forms (form-text (first xs))) 0))) r))
      (= (head-name v) "ns")
      (let [r (vs.core/rt-try-any (fn [] (eval-ns-form! f v)))]
        (if (caught? r) (raise! :eval r) nil))
      :else
      (let [node (vs.core/rt-try-any
                   (fn [] (vs.analyzer/vs-analyze f (vs.analyzer-scope/sc-new) (nsc-for (ev/current-ns)) -analyze-opts)))]
        (if (caught? node)
          (raise! :analyze node)
          (let [r (vs.core/rt-try-any (fn [] (ev/ev node)))]
            (if (caught? r) (raise! :eval r) (do (capture-meta! v) r))))))))

(defn- read-forms
  "every form of text, read by the compiler's reader (the REPL's check first: the reader traps on some malformed
   input), a read failure raised as Clojure's reader raises one"
  [text]
  (let [why (rd/check text)]
    (if why
      (throw (reader-exception why))
      (let [forms (vs.core/rt-try-any (fn [] (vs.reader/read-string-all text nil)))]
        (if (caught? forms) (throw (reader-exception (str (vs.core/rt-thrown-value forms)))) forms)))))

(defn eval-value
  "Clojure's eval: the data form x (form-text, then the reader) evaluated -> its value"
  [x]
  (let [forms (read-forms (form-text x))]
    (if (= 0 (count forms)) nil (eval1 (nth forms 0)))))

(defn load-text
  "Clojure's load-string: every form of text evaluated in order -> the last one's value, the namespace it began in
   current again afterwards"
  [text]
  (let [ns0 (ev/current-ns)
        forms (read-forms text)
        r (vs.core/rt-try-any
            (fn [] (loop [i 0 v nil] (if (< i (count forms)) (recur (inc i) (eval1 (nth forms i))) v))))]
    (swap! ev/ctx assoc :ns ns0)
    (if (caught? r) (vs.core/rt-rethrow (if (vs.core/rt-thrown? r) r (vs.core/rt-thrown-value r))) r)))

(defn- load-path
  "Clojure's load-file: the file's text loaded as load-string loads one; a file that cannot be read is
   FileNotFoundException"
  [path]
  (let [t (try-slurp path)]
    (if (string? t)
      (load-text t)
      (throw (vs.core/prog-h-throwable "java.io.FileNotFoundException" (str path " (No such file or directory)"))))))

(defn- core-head
  "the form x with its clojure.core/ head bare when the bare name is one of the compiler's macros (the analyzer's
   expander dispatches on bare names), else x"
  [x]
  (let [h (first x)]
    (if (and (symbol? h) (= (namespace h) "clojure.core") (vs.analyzer/lookup-macro (name h)))
      (cons (symbol (name h)) (rest x))
      x)))

(defn- core-call?
  "x's head is the symbol nm, bare or clojure.core/"
  [x nm]
  (let [h (first x)]
    (and (symbol? h) (= (name h) nm) (or (nil? (namespace h)) (= (namespace h) "clojure.core")))))

;; defmacro: the analyzer defines a macro itself, so the compiler's expander has no defmacro — its expansion is built
;; here, as data. Docstrings and attr-maps keep their places ahead of the arities (Clojure's name prefix), and each
;; arity takes the &form &env every macro fn is called with.

(defn- macro-prefix
  "defmacro's args -> [the docstrings and attr-maps ahead of the first arity, in order; the args after them]"
  [args]
  (loop [p [] as (seq args)]
    (let [a (first as)]
      (if (or (string? a) (map? a)) (recur (conj p a) (next as)) [p as]))))

(defn- macro-arity
  "a defmacro arity ([params] body…) as Clojure's defmacro makes it: ([&form &env params…] body…)"
  [c]
  (cons (vec (list* (symbol "&form") (symbol "&env") (first c))) (rest c)))

(defn- macro-arities
  "the args after defmacro's prefix as arities: a lone [params] body… is one; an attr-map after them is kept, and
   ends the walk, as Clojure's add-args ends it"
  [fdecl]
  (loop [ds (if (vector? (first fdecl)) (list fdecl) (seq fdecl)) out []]
    (cond (nil? ds) out
          (map? (first ds)) (conj out (first ds))
          :else (recur (next ds) (conj out (macro-arity (first ds)))))))

(defn- defmacro-expansion
  "(defmacro name …) as Clojure's defmacro expands it: (do (clojure.core/defn name prefix… arity…) (. (var name)
   (setMacro)) (var name))"
  [x]
  (let [nm (second x)
        [prefix fdecl] (macro-prefix (nnext x))]
    (list (symbol "do")
          (apply list (symbol "clojure.core" "defn") nm (concat prefix (macro-arities fdecl)))
          (list (symbol ".") (list (symbol "var") nm) (list (symbol "setMacro")))
          (list (symbol "var") nm))))

;; defn: the analyzer attaches a defn's var metadata itself (analyzer.vs defn-meta-form), so the compiler's expansion
;; names the var with a bare symbol — the metadata Clojure's defn puts on that symbol is added here.

(defn- defn-arglist
  "an arity's params as :arglists shows them: a leading &form &env (a macro's implicit params) elided, as Clojure's
   sigs elides them"
  [c]
  (let [a (first c)]
    (if (and (vector? a) (> (count a) 1) (= (symbol "&form") (nth a 0))) (subvec a 2) a)))

(defn- defn-var-meta
  "the metadata Clojure's defn gives the name of (defn name & fdecl): {:arglists (quote (params…))}, :doc for a
   docstring, then the leading attr-map's entries and a multi-arity form's trailing one's, a later entry winning"
  [fdecl]
  (let [doc? (string? (first fdecl))
        doc (first fdecl)
        fdecl (if doc? (next fdecl) fdecl)
        lead (if (map? (first fdecl)) (first fdecl) nil)
        fdecl (if (nil? lead) fdecl (next fdecl))
        ;; a lone [params] body… is one arity: only a multi-arity form ends in an attr-map
        fdecl (if (vector? (first fdecl)) (list fdecl) fdecl)
        trail (if (map? (last fdecl)) (last fdecl) nil)
        fdecl (if (nil? trail) fdecl (butlast fdecl))]
    (merge {:arglists (list (symbol "quote") (apply list (map defn-arglist fdecl)))}
           (if doc? {:doc doc} nil) lead trail)))

(defn- defn-named
  "e, the compiler's expansion (def name …) of the data form (defn …) x, its name given Clojure's defn metadata over
   the name's own — the data form's name's too, which form-text does not print; a name that is no symbol leaves e
   as it is"
  [e x]
  (let [nm (second e)]
    (if (symbol? nm)
      (list* (first e) (with-meta nm (merge (meta nm) (meta (second x)) (defn-var-meta (nnext x)))) (nnext e))
      e)))

(defn- expand1
  "the data form x's one-step expansion: a defmacro's Clojure's (defmacro-expansion); else the compiler's expander's
   (vs.analyzer lookup-macro / apply-macro: the macros the analyzer expands), a defn's name given Clojure's metadata
   (defn-named); else x itself"
  [x]
  (if (and (seq? x) (seq x))
    (if (and (core-call? x "defmacro") (next x))
      (defmacro-expansion x)
      (let [f (nth (read-forms (form-text (core-head x))) 0)
            nm (vs.analyzer/macro-head-name f)
            bn (if nm (vs.analyzer/lookup-macro nm) nil)]
        (if (and bn (vs.macros/builtin-macro-form? bn f))
          (let [e (ev/form-val (vs.analyzer/apply-macro bn f))]
            (if (core-call? x "defn") (defn-named e x) e))
          x)))
    x))

(defn- expand-all
  "macroexpand: expand1 until the form's head names no macro"
  [x]
  (loop [x x]
    (let [y (expand1 x)] (if (identical? x y) x (recur y)))))

(defn adopt-ns!
  "namespace context from x, a program's own ns form as data (vs.repl.embed: a program compiled with the REPL), without
   loading what it requires — the program carries its libraries compiled, the core the namespaces it carries -> the
   namespace's name"
  [x]
  (let [f (nth (read-forms (form-text x)) 0)
        c (vs.analyzer-scope/parse-ns-form f)
        nm (str (second x))]
    (doseq [o (ev/all-own-names)] (vs.analyzer-scope/nsc-add-def! c o))
    (refer-more-core! c)
    (swap! namespaces assoc nm c)
    (vs.analyzer-scope/nsc-register! c)
    (swap! loaded conj nm)
    nm))

(defn runtime-compiler
  "the \" vs-repl\" var's function: (op arg) -> what the op answers"
  [op x]
  (cond
    (= op :eval) (eval-value x)
    (= op :load-string) (load-text x)
    (= op :load-file) (load-path x)
    (= op :macroexpand-1) (expand1 x)
    (= op :macroexpand) (expand-all x)
    (= op :in-ns) (r-in-ns x)
    :else (throw (ex-info (str "vs.repl: no runtime-compiler op " op) {:op op}))))

;; ── completion ──────────────────────────────────────────────────────────────────────────────────────────────

(defn completions
  "[name kind] for every name starting with prefix, in namespace nm: its vars bare, every var qualified, its
   aliases' vars through the alias, the runtime's vocabulary, the session vars; kind is :var or :function"
  [nm prefix]
  (if (= "" prefix)
    []
    (let [own (keep (fn [k] (let [p (str nm "/")] (when (str/starts-with? k p) (subs k (count p))))) (keys @ev/globals))
          aliased (let [a (or (nth (ev/split-name prefix) 0)
                              (when (str/ends-with? prefix "/") (subs prefix 0 (dec (count prefix)))))]
                    (if a
                      (let [full (vs.analyzer-scope/nsc-resolve-alias (nsc-for nm) a)]
                        (if (string? full)
                          (keep (fn [k] (when (str/starts-with? k (str full "/")) (str a "/" (subs k (inc (count full))))))
                                (concat (keys @ev/globals) (keys @ev/vocab)))
                          []))
                      []))
          vars (set (concat own aliased (keys @ev/globals) (ev/all-own-names)))
          names (concat vars (keys @ev/vocab))]
      (vec (map (fn [n] [n (if (contains? vars n) :var :function)])
                (sort (distinct (filter (fn [n] (str/starts-with? n prefix)) names))))))))

;; ── the classpath: VS_REPL_PATH (':'-separated absolute roots), then the project's deps.edn ────────────────

(defn- split-colon [s]
  (if (or (nil? s) (= "" s))
    []
    (loop [i 0 start 0 out []]
      (cond (= i (.-length s)) (vec (remove (fn [p] (= "" p)) (conj out (.slice s start i))))
            (= 58 (.charCodeAt s i)) (recur (inc i) (inc i) (conj out (.slice s start i)))
            :else (recur (inc i) start out)))))

(def unfetched (atom []))   ;; git deps deps.edn names that are not on disk: [lib sha] — named, never a silent miss

(defn- git-src
  "the source root of a git dep already fetched by the Clojure CLI: ~/.gitlibs/libs/<lib>/<sha>/src, or nil"
  [lib c]
  (let [sha (or (:git/sha c) (:sha c))
        home (System/getenv "HOME")]
    (if (and sha home)
      (let [p (str home "/.gitlibs/libs/" lib "/" sha "/src")]
        (if (string? (vs.core/rt-try-any (fn [] (slurp (str home "/.gitlibs/libs/" lib "/" sha "/deps.edn")))))
          p
          (do (swap! unfetched conj [(str lib) sha]) nil)))
      nil)))

(defn- deps-paths
  "the absolute :paths of deps.edn at root, its :local/root deps' src and its git deps already fetched
   (~/.gitlibs), read with the REPL's own checked reader; no deps.edn -> root/src (Clojure's default :paths). Git
   and npm coordinates that are not on disk need a fetch — the network, the host's — so v1 names them (unfetched)"
  [root]
  (let [t (vs.core/rt-try-any (fn [] (slurp (str root "/deps.edn"))))]
    (cond
      (or (vs.core/rt-thrown? t) (vs.core/rt-trip? t) (not (string? t))) [(str root "/src")]
      (rd/check t) []
      :else
      (let [m (read-string t)
            abs (fn [p] (if (str/starts-with? (str p) "/") (str p) (str root "/" p)))
            own (map abs (or (:paths m) ["src"]))
            deps (keep (fn [[lib c]]
                         (cond (not (map? c)) nil
                               (:local/root c) (str (abs (:local/root c)) "/src")
                               (or (:git/sha c) (:sha c)) (git-src lib c)
                               (:npm/version c) (refuse-js-module (str lib))    ;; no JavaScript host (L11 C20)
                               :else nil))
                       (:deps m))]
        (vec (concat own deps))))))

(defn project-classpath
  "VS_REPL_PATH's roots, then the deps.edn paths of the project root (VS_REPL_ROOT, else PWD)"
  []
  (let [root (or (System/getenv "VS_REPL_ROOT") (System/getenv "PWD") "")]
    ;; the program's own source directory leads (VSv1 basePaths ['.'], L11 C14 on the REPL leg), when the launcher named it
    (vec (distinct (concat (if (source-dir) [(source-dir)] [])
                           (split-colon (System/getenv "VS_REPL_PATH"))
                           (if (= "" root) [] (deps-paths root))
                           (language-roots))))))

;; ── the journal: a rebuild replays it (ruling 2) ────────────────────────────────────────────────────────────

(defn journal-encode
  "entries as `<len>:<session><len>:<ns><len>:<text><len>:<kind>` records (byte lengths), concatenated; kind is
   \"file\" for an input loaded as a file, else empty"
  [entries]
  (apply str (map (fn [e] (let [k (or (:kind e) "")]
                            (str (.-length (:session e)) ":" (:session e) (.-length (:ns e)) ":" (:ns e)
                                 (.-length (:text e)) ":" (:text e) (.-length k) ":" k)))
                  entries)))

(defn- take-field
  "the field at i -> [text next-index] (the length is read digit by digit: `parse-long` trips in this runtime)"
  [s i]
  (let [len (.-length s)
        [j n] (loop [j i n 0]
                (cond (>= j len) [nil 0]
                      (= 58 (.charCodeAt s j)) [j n]
                      :else (recur (inc j) (+ (* 10 n) (- (.charCodeAt s j) 48)))))]
    (if (or (nil? j) (> (+ (inc j) n) len))
      [nil len]                                     ;; a truncated record: the journal ends here
      [(.slice s (inc j) (+ (inc j) n)) (+ (inc j) n)])))

(defn journal-decode [s]
  (loop [i 0 out []]
    (if (>= i (.-length s))
      out
      (let [[sid i] (take-field s i) [nm i] (take-field s i) [text i] (take-field s i) [kind i] (take-field s i)]
        (if (nil? kind)
          out
          (recur i (conj out {:session sid :ns nm :text text :kind kind})))))))
