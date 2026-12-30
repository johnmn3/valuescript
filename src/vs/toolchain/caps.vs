(ns vs.toolchain.caps
  "THE HOST-NAME TABLE (type-system unit 4, step 1; docs/type-system/U4-capabilities.md §2.2; release-model §11 G2).

   A record reaches a host only by naming a host-bound name the pair binds at load. This namespace is the ONE table
   of those names: `host-vars` (name -> labels), `js-effects` (js/ arms, by prefix) and `pure-exports` (host-prefixed
   kernel rows that reach no host, each with its reason). A label is a `vs.cap/capabilities` name or one of
   `constraint-labels`. The release check (`vs.toolchain.release` `direct-caps`) reads it through `label-of`; a name
   under a strict host prefix that no table holds is refused, never passed.

   The kernel's rows are DERIVED, not hand-listed. Every WASI call of the artifact is made in two kernel ports
   (boot.vs, the driver, and program_runtime.vs; `wasi-ports`). `derive-kernel` reads program_runtime.vs as text and
   answers, for every `prog:<name>` export and every ground row, the wasi_snapshot_preview1 imports its body reaches
   through the module's own `wasm/defn` calls, mapped through `vs.toolchain.build-proof/preview1-caps`. `kernel-labels`
   is the committed result; `table-problems` compares the two, so a kernel port edit that moves a row fails the table's
   test (test/vs/u4_labels_test.vs) until the table is regenerated (`table-text`).

   What the call graph cannot see is DECLARED, each entry with its reason and a shape the derivation re-checks; an
   entry the port no longer matches makes the derivation throw (:caps/stale), so no list outlives its evidence:
   `kernel-own` (host calls that are the image's own, not a program's reach), `kernel-own-edges`, `kernel-unwinds`
   (a throw the driver answers with a host call), `kernel-by-name` (arms of the by-name value read: the NAME carries
   the label), `kernel-modules` (what a call into each imported module can reach), `kernel-prefix-labels`,
   `kernel-label-overrides` (labels a row derives but cannot use) and `pure-exports`.

   Pure data and text: nothing here touches a host. The compile-side check (unit 4 steps 3 on) is analyzer code
   (`caps-` functions in analyzer.vs, U1-types-as-facts.md §6) and reads these tables."
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-proof :as proof]))

(defn- fail [kind msg data] (throw (ex-info msg (assoc data :type kind))))

;; ── the declared tables ──────────────────────────────────────────────────────────────────────────────────────────────

(def host-prefixes
  "the prefixes a host-bound name is spelled under. A kernel export under one is labelled (`host-vars`) or declared
   pure (`pure-exports`): exactly one of the two"
  ["System/" "Thread/" "wasi/" "js/" "mmap/"])

(def open-prefixes
  "the host prefixes under which a name in NO table is an unserved or computation arm, not a refusal, each with its
   reason. Every other prefix of `host-prefixes` is strict: unknown = refused"
  {"js/" "the artifact imports wasi_snapshot_preview1 only and every WASI call is the kernel's, so a js/ name reaches a host only through a kernel row (derived: js/process.exit, the js/process.env. arm) or an arm the analyzer lowers to one (js-effects); the analyzer refuses a js/ name outside its JS-ARMS roster in a user namespace (analyzer_scope.vs js-arm?), and the records' leaf tables spell js/ string constants beside names (\"js/\", \"js/$\": vs.analyzer's own), which a strict rule would refuse"})

(def constraint-labels
  "labels that are not registry names: unit 3's allocation label, raw memory through an embedder's window, and a
   by-name resolver"
  #{:alloc :vs/raw-memory :vs/by-name})

(def wasi-module "wasi_snapshot_preview1")

(def wasi-ports
  "the kernel ports that import WASI, each with what it is. No other port under src/vs/kernel/wasm imports it (the
   table's test reads every port)"
  {"boot.vs" "the driver: it runs before and around a program and exports no name a program calls (no prog: row)"
   "program_runtime.vs" "the program legs: every prog: row and every ground row"})

(def ports-above
  "the kernel ports above program_runtime.vs: they import its functions (program/…), and it imports none of theirs, so
   nothing they do is reached from a prog: row"
  {"boot.vs" "the driver"
   "mesh.vs" "the thread layer: the mesh's workers and their entry points"})

(def refined-calls
  "a WASI call whose first argument is a known constant reaches that stream or clock only, not preview1-caps' whole
   set: import -> {constant -> labels}. A constant is a literal, or a local every `wasm/set!` of which is a literal
   (`const-values`)"
  {"fd_write"       {1 #{"wasi:cli/stdout" "wasi:io/streams"} 2 #{"wasi:cli/stderr" "wasi:io/streams"}}
   "fd_read"        {0 #{"wasi:cli/stdin" "wasi:io/streams"}}
   "clock_time_get" {0 #{"wasi:clocks/wall-clock"} 1 #{"wasi:clocks/monotonic-clock"}}})

(def kernel-modules
  "every module program_runtime.vs imports from -> [what a call into it can reach, why]. :host = the WASI imports
   themselves; :none = nothing (the module imports no host and does not call back); a vector = the program-runtime
   functions the module calls back (its `program/` imports: a call into it may run them); :value = a call of a
   function value or of a name, whose labels are the callee's own row"
  {"wasi_snapshot_preview1" [:host "the host"]
   "env"      [:none "the shared memory"]
   "kernel"   [:none "kernel.wasm (the slab, the collections, the tally): it imports no host and nothing above it"]
   "runtime"  [:none "runtime.wasm: its imports are the kernel's"]
   "closures" [:none "closures.vs: closure records; it imports the kernel and the runtime only"]
   "vars"     [["katom" "kcas" "leg!buf"] "vars.vs calls back by its three program/ imports (a Var's atom, its CAS, the leg buffer)"]
   "bake"     [:value "the linked image's dispatchers and invoke trampolines: a call of a function value or of a name. The callee's own row carries its labels (unit 3's latent effects), not the kernel row that makes the call"]})

(def kernel-own
  "functions whose host calls are the image's own, not a program's reach: cut from every row. name -> [shape why].
   Shape :fault = a fatal report: it returns nothing, its only host call is fd_write on the literal fd 2 and it ends in
   `wasm/unreachable`. A set = it returns nothing and calls exactly these imports"
  {"slab_full"    [:fault "the out-of-memory line: one write to stderr, then the trap (every allocation reaches it)"]
   "deref_wedged" [:fault "the wedged-deref line: one write to stderr, then the trap"]
   "eek_issue"    [#{"random_get"} "the slab key ring's entropy draw on a won CAS: it returns nothing and nothing a program reads sees the pool"]})

(def kernel-own-edges
  "[caller callee] -> why: a call that is the image's own. Re-checked: the call's arguments hold no name but the
   literal builders, so the program passes nothing into it"
  {["pscr_promote_core" "getenv"] "reads the image's own switch VS_STAB_VEC by a fixed name"})

(def kernel-unwinds
  "a function that reaches a host by a throw the driver answers: name -> [answerer import why]. Re-checked: the function
   throws, and the answerer (the function the linked driver calls on a thrown block: boot.vs writes that call into the
   driver it links, so no import form names it) returns nothing and calls the import"
  {"exit_unwind" ["leg!trip" "proc_exit" "System/exit throws the 'exit' block; the driver's leg!trip answers it with proc_exit, outside every try frame"]})

(def kernel-by-name
  "arms of the kernel's by-name value read that reach a host: function -> {callee [kind spelling why]}. The edge is cut
   from the rows that can read a name as a value (`kernel-by-name-rows`), and the NAME carries the callee's labels:
   kind :name = that exact name, :prefix = every name under it. Re-checked: the edges exist, and the function reaches
   no host once they are cut (an undeclared arm fails the derivation)"
  {"var_or_fnval" {"getenv" [:prefix "js/process.env." "a value read of js/process.env.<NAME> is getenv of NAME"]
                   "pargv"  [:name "*command-line-args*" "a value read of *command-line-args* is the argv vector"]}})

(def kernel-prefix-labels
  "exports under a prefix that carry a constraint label by declaration: prefix -> [labels why]"
  {"mmap/" [#{:vs/raw-memory} "loads, stores and atomics on a window the embedder maps: no WASI interface, and outside the slab's rules"]})

(def kernel-label-overrides
  "labels a row derives through a shared helper but cannot use: export -> [dropped labels, why]. A dropped label the
   row no longer derives is stale"
  {"slurp"              [#{"wasi:io/streams" "wasi:cli/stdin"} "its fd_read is on the fd its own path_open returned: a file, never stdin"]
   "wasi/path-read"     [#{"wasi:io/streams" "wasi:cli/stdin"} "its fd_read is on the fd its own path_open returned: a file, never stdin"]
   "vs.analyzer/rt-slurp" [#{"wasi:io/streams" "wasi:cli/stdin"} "slurp's arm: the fd is its own path_open's"]
   "spit"               [#{"wasi:io/streams" "wasi:cli/stdout" "wasi:cli/stderr"} "its fd_write is on the fd its own path_open returned: a file, never stdio"]
   "wasi/path-write"    [#{"wasi:io/streams" "wasi:cli/stdout" "wasi:cli/stderr"} "its fd_write is on the fd its own path_open returned: a file, never stdio"]
   "sleep"              [#{"wasi:clocks/wall-clock"} "its one poll_oneoff subscription is CLOCKID_MONOTONIC (psleep)"]
   "Thread/sleep"       [#{"wasi:clocks/wall-clock"} "its one poll_oneoff subscription is CLOCKID_MONOTONIC (psleep)"]})

(def pure-exports
  "host-prefixed prog: exports that reach no host, each with its reason. A declared list: it names exactly what
   exists, and an entry the kernel no longer exports, or one that derives a label, is stale"
  {"js/Number"       "number coercion: computation"
   "js/isNaN"        "a float test: computation"
   "js/parseFloat"   "text to a double: computation"
   "js/parseInt"     "text to an integer: computation"
   "js/kr.atom_peek" "a read of an atom's slot in the slab: memory, no host"
   "wasi/close"      "fd_close on a descriptor the program already holds: it opens no interface (preview1-caps maps it to none)"})

(def js-effects
  "js/ names (by prefix) that reach a capability through an arm the analyzer lowers. Moved unchanged from
   vs.toolchain.release (2026-12-06 census: the js/ names the records spell are Array/typed-array/Number/Math/Error
   arms, kr.* runtime rows and js/Date)"
  [["js/Date" #{"wasi:clocks/wall-clock"}]
   ["js/performance" #{"wasi:clocks/monotonic-clock"}]
   ["js/setTimeout" #{"wasi:clocks/monotonic-clock"}] ["js/setInterval" #{"wasi:clocks/monotonic-clock"}]
   ["js/clearTimeout" #{"wasi:clocks/monotonic-clock"}] ["js/clearInterval" #{"wasi:clocks/monotonic-clock"}]
   ["js/queueMicrotask" #{"wasi:io/poll"}]
   ["js/process.exit" #{"wasi:cli/exit"}] ["js/process.env" #{"wasi:cli/environment"}]
   ["js/Math.random" #{"wasi:random/random"}] ["js/crypto" #{"wasi:random/random"}]
   ["js/console" #{"wasi:cli/stdout" "wasi:cli/stderr"}]
   ["js/fetch" #{"wasi:http/outgoing-handler" "wasi:http/types"}]])

;; ── reading a port ───────────────────────────────────────────────────────────────────────────────────────────────────
;; A port is read as TEXT: its module region, comments cut at the first `;` of a line. That cut is exact only while the
;; region holds no backslash (no char literal, no escaped quote) and no string runs past its line; both are checked,
;; and a port that breaks either is refused (:caps/unread-port), never half-read.

(def ^:private tok "[^\\s()\\[\\]{}\"]+")
(def ^:private head-re (re-pattern (str "\\((" tok ")")))
(def ^:private name-re (re-pattern (str "^" tok)))
(def ^:private export-re (re-pattern (str "^" tok "\\s+\\{[^{}]*:export\\s+\"([^\"]+)\"")))
(def ^:private none-re (re-pattern (str "^" tok "\\s+\\{[^{}]*:return\\s+:none")))

(defn- cut-comment [l] (let [i (str/index-of l ";")] (if (nil? i) l (subs l 0 i))))

(defn- module-code
  "the code of a port's `module-form`, comments cut"
  [src port]
  (let [a (str/index-of src "(def module-form")]
    (when (nil? a) (fail :caps/unread-port (str port ": no (def module-form") {:port port}))
    (let [b (str/index-of src "\n(def " (inc a))
          code (str/join "\n" (map cut-comment (str/split-lines (if (nil? b) (subs src a) (subs src a b)))))]
      (when (str/includes? code "\\")
        (fail :caps/unread-port (str port ": a backslash in the module's code (a char literal or an escaped quote): the comment cut is not exact") {:port port}))
      code)))

(defn- blank-strings
  "the code with every string literal replaced by 0, so no string's text reads as a form"
  [code port]
  (let [b (str/replace code #"\"[^\"\n]*\"" "0")]
    (when (str/includes? b "\"")
      (fail :caps/unread-port (str port ": a string runs past its line, or a `;` inside a string was cut as a comment") {:port port}))
    b))

(defn- pieces [text marker-re] (vec (rest (str/split text marker-re))))

(defn- read-imports
  "[{:module :fn :call}] of every `(wasm/import <module>/<fn> … [:as <alias>])`; :call is the name a body calls it by"
  [code port]
  (let [ms (re-seq #"\(wasm/import\s+([^()]*)\)" code)]
    (when (not= (count ms) (count (pieces code #"\(wasm/import")))
      (fail :caps/unread-port (str port ": an import form the reader does not read") {:port port}))
    (mapv (fn [m]
            (let [ts (filterv (fn [t] (pos? (count t))) (str/split (nth m 1) #"\s+"))
                  full (first ts)
                  i (str/index-of full "/")
                  as (loop [k 1] (cond (>= (inc k) (count ts)) nil
                                       (= (nth ts k) ":as") (nth ts (inc k))
                                       :else (recur (inc k))))]
              (when (nil? i) (fail :caps/unread-port (str port ": import " full " names no module") {:port port}))
              {:module (subs full 0 i) :fn (subs full (inc i)) :call (or as full)}))
          ms)))

(defn- read-defns
  "[{:name :export :none? :text :heads}] of every `(wasm/defn[-] …)`: :heads is every symbol in head position of its
   body (strings blanked), :text its code from the name on"
  [code blank port]
  (let [cp (pieces code #"\(wasm/defn-? ") bp (pieces blank #"\(wasm/defn-? ")]
    (when (or (not= (count cp) (count bp)) (not= (count cp) (count (pieces code #"\(wasm/defn"))))
      (fail :caps/unread-port (str port ": a wasm/defn the reader does not read") {:port port}))
    (mapv (fn [c b]
            (let [ex (re-find export-re c)]
              {:name (re-find name-re c)
               :export (when ex (nth ex 1))
               :none? (some? (re-find none-re c))
               :text c
               :heads (set (map (fn [m] (nth m 1)) (re-seq head-re b)))}))
          cp bp)))

(defn- read-ground
  "[[leg name target] …] of the port's ground rows that call a function (a row whose target is \":trap\" calls none:
   its arm traps)"
  [src]
  (let [a (str/index-of src "(def ground-rows")]
    (if (nil? a) []
        (let [b (str/index-of src "\n(def " (inc a))
              region (if (nil? b) (subs src a) (subs src a b))]
          (filterv (fn [[_ _ target]] (not= target ":trap"))
                   (mapv (fn [m] [(nth m 1) (nth m 2) (nth m 3)])
                         (re-seq #"\n\s*\[\"([^\"]+)\"\s+\"([^\"]+)\"\s+\"([^\"]+)\"" region)))))))

;; ── a defn as a form ─────────────────────────────────────────────────────────────────────────────────────────────────
;; The few functions that call WASI themselves, and the ones a declared entry names, are read as forms (read-string):
;; which argument a call passes and where a local is assigned are questions about structure.

(defn- form-of [d] (read-string (str "(wasm/defn " (:text d))))

(defn- call-form? [x] (and (sequential? x) (not (vector? x)) (symbol? (first x))))
(defn- head [x] (when (call-form? x) (str (first x))))

(defn- sub-forms
  "x and every form inside it"
  [x]
  (if (coll? x) (reduce (fn [acc y] (into acc (sub-forms y))) [x] (seq x)) [x]))

(defn- mentions? [x nm] (boolean (some (fn [y] (and (symbol? y) (= nm (str y)))) (sub-forms x))))

(defn- let-names
  "{name init} of a wasm/let binding vector `[n 0 t :- :i64 0 …]`"
  [bv]
  (loop [i 0 out {}]
    (if (>= i (count bv)) out
        (let [typed? (and (< (inc i) (count bv)) (= :- (nth bv (inc i))))
              vi (if typed? (+ i 3) (inc i))]
          (recur (inc vi) (assoc out (str (nth bv i)) (when (< vi (count bv)) (nth bv vi))))))))

(defn- set-of? [x nm] (and (= "wasm/set!" (head x)) (= 3 (count x)) (symbol? (second x)) (= nm (str (second x)))))

(defn const-values
  "the integers local `nm` can hold at any use inside defn form `d`, or nil when that is not known. Known = `nm` is
   declared by exactly one wasm/let of the defn and is no parameter, and every wasm/set! of it stores an integer
   literal. Its initial value counts unless the let's body assigns it, as a statement of its own, before any other
   statement names it (structured control flow cannot enter a sequence past that statement)"
  [d nm]
  (let [fs (sub-forms d)
        params (first (filter vector? (drop 2 d)))
        lets (filterv (fn [f] (and (= "wasm/let" (head f)) (vector? (second f)) (contains? (let-names (second f)) nm))) fs)
        sets (filterv (fn [f] (and (= "wasm/set!" (head f)) (symbol? (second f)) (= nm (str (second f))))) fs)]
    (when (and (= 1 (count lets))
               (not (some (fn [p] (and (symbol? p) (= nm (str p)))) params))
               (every? (fn [f] (and (= 3 (count f)) (integer? (nth f 2)))) sets))
      (let [l (first lets)
            init (get (let-names (second l)) nm)
            body (vec (drop 2 l))
            k (loop [i 0] (cond (>= i (count body)) nil (set-of? (nth body i) nm) i :else (recur (inc i))))
            definite? (and (some? k) (not (some (fn [s] (mentions? s nm)) (take k body))))
            vals (set (map (fn [f] (nth f 2)) sets))]
        (cond definite? vals
              (integer? init) (conj vals init)
              :else nil)))))

(defn- wasi-calls
  "[[import first-argument] …] of every WASI call in defn form `d`"
  [d wasi-call]
  (vec (keep (fn [f] (when-let [h (head f)] (when-let [w (get wasi-call h)] [w (when (> (count f) 1) (second f))])))
             (sub-forms d))))

(defn- call-labels [d [w a]]
  (let [whole (get proof/preview1-caps w) ref (get refined-calls w)]
    (when (nil? whole)
      (fail :caps/unknown-import (str "wasi_snapshot_preview1/" w " is in no row of build-proof's preview1-caps") {:import w}))
    (if (nil? ref) whole
        (let [vals (cond (integer? a) #{a} (symbol? a) (const-values d (str a)) :else nil)]
          (if (and (seq vals) (every? (fn [v] (contains? ref v)) vals))
            (reduce into #{} (map (fn [v] (get ref v)) vals))
            whole)))))

(defn- last-statement [d] (let [l (last d)] (if (= "wasm/let" (head l)) (last l) l)))

;; ── the derivation ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn- stale [what] (fail :caps/stale (str "stale: " what) {}))

(defn- export-name
  "the name a `prog:<name>[/<arity>]` export serves, or nil for another export"
  [ex]
  (when (and ex (str/starts-with? ex "prog:"))
    (let [nm (subs ex 5) m (re-matches #"(.+)/[0-9]+" nm)] (if m (nth m 1) nm))))

(defn- reach-of
  "{function #{labels}}: the least fixed point of direct labels over the call edges"
  [calls direct]
  (let [rev (reduce (fn [m [k cs]] (reduce (fn [m c] (assoc m c (conj (get m c #{}) k))) m cs)) {} calls)]
    (loop [todo (vec (keys direct)) reach direct]
      (if (empty? todo) reach
          (let [n (peek todo) ls (get reach n)
                [todo reach] (reduce (fn [[t r] c]
                                       (let [have (get r c #{})]
                                         (if (every? (fn [l] (contains? have l)) ls) [t r]
                                             [(conj t c) (assoc r c (into have ls))])))
                                     [(pop todo) reach] (get rev n #{}))]
            (recur todo reach))))))

(defn- callers-of
  "every function from which `target` is reachable over the call edges, target included"
  [calls target]
  (let [rev (reduce (fn [m [k cs]] (reduce (fn [m c] (assoc m c (conj (get m c #{}) k))) m cs)) {} calls)]
    (loop [todo [target] seen #{target}]
      (if (empty? todo) seen
          (let [new (remove seen (get rev (peek todo) #{}))]
            (recur (into (pop todo) new) (into seen new)))))))

(defn derive-kernel
  "{:labels {name #{labels}} :names {name #{labels}} :prefixes {prefix #{labels}} :by-name-rows #{export names}
    :exports #{every prog: export name} :ground #{every ground-row name}} from the kernel port sources
   (program_runtime.vs, boot.vs). :labels holds every prog: export and ground-row name that reaches a label, the
   declared cuts and prefix labels applied, before `kernel-label-overrides`. Throws :caps/unread-port for a port it
   cannot read whole, :caps/stale for a declared entry the port no longer matches"
  [runtime-src boot-src]
  (let [port "program_runtime.vs"
        code (module-code runtime-src port)
        imports (read-imports code port)
        defns (read-defns code (blank-strings code port) port)
        by-name (into {} (map (fn [d] [(:name d) d]) defns))
        import-of (into {} (map (fn [i] [(:call i) i]) imports))
        boot-code (module-code boot-src "boot.vs")]
    (when (not= (count by-name) (count defns)) (fail :caps/unread-port (str port ": two wasm/defn share a name") {:port port}))
    (when-let [n (first (filter (fn [n] (contains? import-of n)) (keys by-name)))]
      (fail :caps/unread-port (str port ": " n " is both a wasm/defn and an import") {:port port}))
    (when (str/includes? boot-code "{:export \"prog:")
      (fail :caps/unread-port "boot.vs exports a prog: row: the table reads program_runtime.vs's only" {:port "boot.vs"}))
    ;; every imported module is classified, and every classified module is imported
    (doseq [m (distinct (map :module imports))]
      (when-not (contains? kernel-modules m)
        (fail :caps/unread-port (str port " imports from module " m ", which kernel-modules does not classify") {:module m})))
    (doseq [m (keys kernel-modules)]
      (when-not (some (fn [i] (= m (:module i))) imports) (stale (str "kernel-modules names " m ", which " port " does not import"))))
    (let [reentry (fn [m] (let [k (first (get kernel-modules m))] (if (vector? k) k [])))
          _ (doseq [m (keys kernel-modules) t (reentry m)]
              (when-not (contains? by-name t) (stale (str "kernel-modules: " m " calls back " t ", which " port " does not define"))))
          ;; the call edges: a head that names a defn, plus the callbacks of a module the defn calls into
          edges (into {} (map (fn [d]
                                (let [hs (:heads d)
                                      own (set (filter (fn [h] (and (contains? by-name h) (not= h (:name d)))) hs))
                                      back (mapcat (fn [h] (if-let [i (get import-of h)] (reentry (:module i)) [])) hs)]
                                  [(:name d) (into own back)]))
                              defns))
          wasi-call (into {} (keep (fn [i] (when (= wasi-module (:module i)) [(:call i) (:fn i)])) imports))
          hosts (filterv (fn [d] (some (fn [h] (contains? wasi-call h)) (:heads d))) defns)
          forms (into {} (map (fn [d] [(:name d) (form-of d)]) hosts))
          calls-in (fn [n] (wasi-calls (get forms n) wasi-call))
          _ (doseq [d hosts]
              (when (not= (set (map first (calls-in (:name d)))) (set (keep (fn [h] (get wasi-call h)) (:heads d))))
                (fail :caps/unread-port (str port ": " (:name d) " reads differently as text and as a form") {:defn (:name d)})))
          ;; the declared entries, each re-checked against the port
          _ (doseq [[n [shape _]] kernel-own]
              (let [d (get by-name n) cs (when (contains? forms n) (calls-in n))]
                (cond (nil? d) (stale (str "kernel-own names " n ", which " port " does not define"))
                      (empty? cs) (stale (str "kernel-own names " n ", which calls no host"))
                      (not (:none? d)) (stale (str "kernel-own names " n ", which returns a value"))
                      (= shape :fault)
                      (when-not (and (every? (fn [[w a]] (and (= w "fd_write") (= a 2))) cs)
                                     (= "wasm/unreachable" (head (last-statement (get forms n)))))
                        (stale (str "kernel-own: " n " is no longer a fatal report (fd_write on the literal 2, then wasm/unreachable)")))
                      :else
                      (when-not (every? (fn [[w _]] (contains? shape w)) cs)
                        (stale (str "kernel-own: " n " calls a host import outside " (pr-str shape)))))))
          _ (doseq [[[caller callee] _] kernel-own-edges]
              (let [d (get by-name caller)]
                (when-not (and d (contains? (get edges caller) callee))
                  (stale (str "kernel-own-edges names " caller " -> " callee ", a call " port " does not make")))
                (doseq [f (sub-forms (form-of d))]
                  (when (= callee (head f))
                    (doseq [x (mapcat sub-forms (rest f))]
                      (when (and (symbol? x) (not (contains? #{"mklit" "wasm/i64-const"} (str x))))
                        (stale (str "kernel-own-edges: " caller " passes " (str x) " to " callee ", not a fixed name"))))))))
          _ (doseq [[n [answer imp _]] kernel-unwinds]
              (when-not (and (contains? by-name n) (contains? (:heads (get by-name n)) "wasm/throw"))
                (stale (str "kernel-unwinds names " n ", which does not throw")))
              (when-not (and (contains? forms answer) (:none? (get by-name answer)) (some (fn [[w _]] (= w imp)) (calls-in answer)))
                (stale (str "kernel-unwinds: " answer " does not answer with " imp))))
          _ (doseq [[n arms] kernel-by-name [callee _] arms]
              (when-not (contains? (get edges n #{}) callee)
                (stale (str "kernel-by-name names " n " -> " callee ", a call " port " does not make"))))
          ;; direct labels, then the cuts
          cut? (fn [caller callee] (or (contains? kernel-own callee)
                                       (contains? kernel-own-edges [caller callee])
                                       (contains? (get kernel-by-name caller {}) callee)))
          cut-edges (into {} (map (fn [[k cs]] [k (if (contains? kernel-own k) #{} (set (remove (fn [c] (cut? k c)) cs)))]) edges))
          direct (reduce (fn [m d]
                           (let [n (:name d)]
                             (if (contains? kernel-own n) m
                                 (let [ls (reduce into #{} (map (fn [c] (call-labels (get forms n) c)) (calls-in n)))]
                                   (if (empty? ls) m (assoc m n ls))))))
                         {} hosts)
          direct (reduce (fn [m [n [_ imp _]]] (assoc m n (into (get m n #{}) (get proof/preview1-caps imp)))) direct kernel-unwinds)
          reach (reach-of cut-edges direct)
          _ (doseq [n (keys kernel-own) c (get edges n)]
              (when (and (not (contains? kernel-own c)) (seq (get reach c)))
                (stale (str "kernel-own: " n " calls " c ", which reaches " (pr-str (get reach c)) " of its own"))))
          _ (doseq [n (keys kernel-by-name)]
              (when (seq (get reach n))
                (fail :caps/unread-port (str port ": " n " reaches " (pr-str (get reach n)) " by an arm kernel-by-name does not declare") {:defn n})))
          ;; the rows: a prog: export's own function, a ground row's target
          exported (keep (fn [d] (when-let [nm (export-name (:export d))] [nm (:name d)])) defns)
          by-export (into {} (keep (fn [d] (when (:export d) [(:export d) (:name d)])) defns))
          ground (mapv (fn [[_ nm target]]
                         (let [f (or (get by-export target) (when (contains? by-name target) target))]
                           (when (nil? f) (fail :caps/unread-port (str port ": ground row " nm " calls " target ", which is no export and no wasm/defn") {:name nm}))
                           [nm f]))
                       (read-ground runtime-src))
          rows (reduce (fn [m [nm f]] (assoc m nm (into (get m nm #{}) (get reach f #{})))) {} (concat exported ground))
          rows (reduce (fn [m [p [ls _]]]
                         (let [hit (filter (fn [nm] (str/starts-with? nm p)) (keys m))]
                           (when (empty? hit) (stale (str "kernel-prefix-labels names " p ", under which the kernel exports nothing")))
                           (reduce (fn [m nm] (assoc m nm (into (get m nm) ls))) m hit)))
                       rows kernel-prefix-labels)
          arm-labels (fn [kind] (into {} (for [[_ arms] kernel-by-name [callee [k spelling _]] arms :when (= k kind)]
                                           [spelling (get reach callee #{})])))
          readers (reduce into #{} (map (fn [n] (callers-of edges n)) (keys kernel-by-name)))]
      {:labels (into {} (filter (fn [[_ ls]] (seq ls)) rows))
       :names (arm-labels :name)
       :prefixes (arm-labels :prefix)
       :by-name-rows (set (keep (fn [[nm f]] (when (contains? readers f) nm)) exported))
       :exports (set (map first exported))
       :ground (set (map first ground))})))

(defn derive-kernel-labels
  "{export name #{labels}} of program_runtime.vs: `derive-kernel`'s :labels"
  [runtime-src boot-src]
  (:labels (derive-kernel runtime-src boot-src)))

;; ── the committed result ─────────────────────────────────────────────────────────────────────────────────────────────
;; BEGIN KERNEL-TABLE (written by `table-text`; test/vs/u4_labels_test.vs holds it equal to the derivation)
(def kernel-labels
  {"System/currentTimeMillis" #{"wasi:clocks/wall-clock"}
   "System/exit" #{"wasi:cli/exit"}
   "System/getenv" #{"wasi:cli/environment"}
   "System/nanoTime" #{"wasi:clocks/monotonic-clock"}
   "Thread/sleep" #{"wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:io/poll"}
   "js/process.exit" #{"wasi:cli/exit"}
   "mmap/add-i32!" #{:vs/raw-memory}
   "mmap/bytes" #{:vs/raw-memory}
   "mmap/bytes!" #{:vs/raw-memory}
   "mmap/cas-i32!" #{:vs/raw-memory}
   "mmap/cas-i64!" #{:vs/raw-memory}
   "mmap/copy!" #{:vs/raw-memory}
   "mmap/f32" #{:vs/raw-memory}
   "mmap/f32!" #{:vs/raw-memory}
   "mmap/f64" #{:vs/raw-memory}
   "mmap/f64!" #{:vs/raw-memory}
   "mmap/i32" #{:vs/raw-memory}
   "mmap/i32!" #{:vs/raw-memory}
   "mmap/i64" #{:vs/raw-memory}
   "mmap/i64!" #{:vs/raw-memory}
   "mmap/load-i32" #{:vs/raw-memory}
   "mmap/load-i64" #{:vs/raw-memory}
   "mmap/notify!" #{:vs/raw-memory}
   "mmap/reserve!" #{:vs/raw-memory}
   "mmap/store-i32!" #{:vs/raw-memory}
   "mmap/store-i64!" #{:vs/raw-memory}
   "mmap/u16" #{:vs/raw-memory}
   "mmap/u16!" #{:vs/raw-memory}
   "mmap/u8" #{:vs/raw-memory}
   "mmap/u8!" #{:vs/raw-memory}
   "mmap/wait-i32" #{:vs/raw-memory}
   "sleep" #{"wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:io/poll"}
   "slurp" #{"wasi:cli/stdin" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"}
   "spit" #{"wasi:cli/stderr" "wasi:cli/stdout" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"}
   "vs.analyzer/rt-slurp" #{"wasi:cli/stdin" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"}
   "vs.core/num-rand" #{"wasi:clocks/monotonic-clock"}
   "vs.core/println-cap" #{"wasi:cli/stderr" "wasi:cli/stdout" "wasi:io/streams"}
   "vs.core/rt-nano-time" #{"wasi:clocks/monotonic-clock"}
   "vs.core/rt-write" #{"wasi:cli/stderr" "wasi:cli/stdout" "wasi:io/streams"}
   "vs.core/rt-write-line" #{"wasi:cli/stderr" "wasi:cli/stdout" "wasi:io/streams"}
   "wasi/fd-filestat" #{"wasi:filesystem/types"}
   "wasi/fd-filetype" #{"wasi:filesystem/types"}
   "wasi/fd-read" #{"wasi:cli/stdin" "wasi:filesystem/types" "wasi:io/streams"}
   "wasi/fd-ready?" #{"wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:io/poll"}
   "wasi/file-size" #{"wasi:filesystem/types"}
   "wasi/open" #{"wasi:filesystem/preopens" "wasi:filesystem/types"}
   "wasi/path-create-directory" #{"wasi:filesystem/preopens" "wasi:filesystem/types"}
   "wasi/path-filestat" #{"wasi:filesystem/preopens" "wasi:filesystem/types"}
   "wasi/path-read" #{"wasi:cli/stdin" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"}
   "wasi/path-readdir" #{"wasi:filesystem/preopens" "wasi:filesystem/types"}
   "wasi/path-remove-directory" #{"wasi:filesystem/preopens" "wasi:filesystem/types"}
   "wasi/path-rename" #{"wasi:filesystem/preopens" "wasi:filesystem/types"}
   "wasi/path-unlink-file" #{"wasi:filesystem/preopens" "wasi:filesystem/types"}
   "wasi/path-write" #{"wasi:cli/stderr" "wasi:cli/stdout" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"}
   "wasi/pread!" #{"wasi:filesystem/types"}})
(def kernel-name-labels
  {"*command-line-args*" #{"wasi:cli/environment"}})
(def kernel-prefix-name-labels
  {"js/process.env." #{"wasi:cli/environment"}})
(def kernel-by-name-rows
  ;; each name cut from a longer constant (`cut-text`): never the bare text of a by-name row
  #{(subs "lookup-value " 0 12)
    (subs "lookup-value/L " 0 14)
    (subs "vs.core/rt-ptc-call1 " 0 20)
    (subs "vs.core/rt-ptc-call2 " 0 20)
    (subs "vs.core/rt-ptc-call3 " 0 20)
    (subs "vs.core/rt-ptc-fn " 0 17)})
;; END KERNEL-TABLE

(defn- label-text [l] (pr-str l))
(defn- set-text [s] (str "#{" (str/join " " (sort (map label-text s))) "}"))
(defn- map-text [nm m]
  (str "(def " nm "\n  {"
       (str/join "\n   " (map (fn [k] (str (pr-str k) " " (set-text (get m k)))) (sort (keys m))))
       "})\n"))

(defn- cut-text
  "a by-name row's name as source text, cut from the name and one space: `(subs \"<name> \" 0 <length>)`. A bare
   constant equal to a by-name row's name is that row's closure cid in THE LINK (rule (3), boot.vs $lk_dsite), and the
   core walk of every program that requires this namespace takes the coarse fallback. MEASURED on pair u4pair3
   (2563b95a84b4c148), a program requiring only this namespace: E 896 14156 33687841 0 with the bare names"
  [nm]
  (str "(subs " (pr-str (str nm " ")) " 0 " (count nm) ")"))

(defn table-text
  "the KERNEL-TABLE block of this file for a `derive-kernel` result"
  [d]
  (str (map-text "kernel-labels" (:labels d))
       (map-text "kernel-name-labels" (:names d))
       (map-text "kernel-prefix-name-labels" (:prefixes d))
       "(def kernel-by-name-rows\n"
       "  ;; each name cut from a longer constant (`cut-text`): never the bare text of a by-name row\n"
       "  #{" (str/join "\n    " (map cut-text (sort (:by-name-rows d)))) "})\n"))

;; ── the one table ────────────────────────────────────────────────────────────────────────────────────────────────────

(def host-vars
  "host-bound name -> #{labels}: `kernel-labels` with the overrides applied, plus the names the kernel serves by a
   by-name arm. The ONLY table of host-bound names"
  (merge (reduce (fn [m [nm [dropped _]]]
                   (if (contains? m nm) (assoc m nm (reduce disj (get m nm) dropped)) m))
                 kernel-labels kernel-label-overrides)
         kernel-name-labels))

(defn js-caps
  "the labels a js/ name reaches through `js-effects` (#{} for an arm it does not list)"
  [nm]
  (or (some (fn [[p cs]] (when (str/starts-with? nm p) cs)) js-effects) #{}))

(defn protocol-labels
  "{\"vs.cap/<method>\" #{capability}} for every method of every protocol of vs.cap/protocols: a call of the method
   carries its protocol's capability, whatever implements it. A facet's :facet-methods are methods of the protocol it
   is a facet of: they carry the facet's capability beside that protocol's"
  []
  (reduce (fn [m [_ p]]
            (reduce (fn [m k] (let [nm (str "vs.cap/" (name k))] (assoc m nm (conj (get m nm #{}) (:capability p)))))
                    m (concat (keys (:methods p)) (:facet-methods p))))
          {} cap/protocols))

(defn frame-labels
  "the labels of a vs.host frame op of family `family` (a keyword or a string); nil (a family that is not a literal)
   answers every family's labels"
  [family]
  (if (nil? family)
    (reduce into #{} (vals proof/frame-caps))
    (or (get proof/frame-caps (name family))
        (fail :caps/unknown-frame (str "vs.host frame family " (name family) " is in no row of build-proof's frame-caps") {:family family}))))

(def ^:private protocol-label-table (protocol-labels))

(defn- strict-prefix [nm] (first (filter (fn [p] (and (str/starts-with? nm p) (not (contains? open-prefixes p)))) host-prefixes)))

(defn unknown-host-name?
  "true for a name under a strict host prefix (every prefix of host-prefixes outside open-prefixes) that no table
   holds: unknown = refused"
  [nm]
  (and (some? (strict-prefix nm)) (not (contains? host-vars nm)) (not (contains? pure-exports nm))))

(defn label-of
  "the labels the name `nm` reaches: a set for a host-bound name, nil for any other. Throws :caps/unknown-host-name for
   a name under a strict host prefix that no table holds (unknown = refused)"
  [nm]
  (when (unknown-host-name? nm)
    (fail :caps/unknown-host-name
          (str "CAP REFUSED: " nm " is a host-bound name (" (strict-prefix nm) ") that the host-name table does not map (unknown = refused)")
          {:name nm}))
  (let [arm (some (fn [[p ls]] (when (str/starts-with? nm p) ls)) kernel-prefix-name-labels)
        js (when (str/starts-with? nm "js/") (js-caps nm))
        ls (reduce into #{} (remove nil? [(get host-vars nm) (get protocol-label-table nm) arm js]))]
    (when (seq ls) ls)))

(defn table-problems
  "what the committed tables get wrong against a `derive-kernel` result: [] when they hold. Each line names its fix"
  [d]
  (let [prefixed? (fn [nm] (some (fn [p] (str/starts-with? nm p)) host-prefixes))
        diff (fn [what have want]
               (when (not= have want)
                 (str what " is stale against the kernel ports (regenerate the KERNEL-TABLE block with table-text): "
                      (pr-str (vec (sort (map pr-str (filter (fn [k] (not= (get have k) (get want k))) (distinct (concat (keys have) (keys want)))))))))))]
    (vec (remove nil?
                 (concat
                  [(diff "kernel-labels" kernel-labels (:labels d))
                   (diff "kernel-name-labels" kernel-name-labels (:names d))
                   (diff "kernel-prefix-name-labels" kernel-prefix-name-labels (:prefixes d))
                   (when (not= kernel-by-name-rows (:by-name-rows d)) "kernel-by-name-rows is stale against the kernel ports (regenerate the KERNEL-TABLE block with table-text)")]
                  (for [[nm [dropped _]] kernel-label-overrides]
                    (cond (not (contains? (:labels d) nm)) (str "kernel-label-overrides names " nm ", which derives no label")
                          (not (every? (fn [l] (contains? (get (:labels d) nm) l)) dropped))
                          (str "kernel-label-overrides drops a label " nm " no longer derives")))
                  (for [nm (keys pure-exports)]
                    (cond (not (contains? (:exports d) nm)) (str "pure-exports names " nm ", which the kernel does not export")
                          (contains? (:labels d) nm) (str "pure-exports names " nm ", which derives " (pr-str (get (:labels d) nm)))))
                  (for [nm (sort (:exports d)) :when (and (prefixed? nm) (not (contains? (:labels d) nm)) (not (contains? pure-exports nm)))]
                    (str "the kernel exports " nm ", which reaches no label and is not in pure-exports: declare it pure, with its reason"))
                  (for [[nm ls] (concat (:labels d) (:names d) (:prefixes d)) l ls
                        :when (not (or (contains? cap/capabilities l) (contains? constraint-labels l)))]
                    (str nm " carries " (pr-str l) ", which is no registry name and no constraint label"))
                  (for [[p ls] (:prefixes d) :when (and (str/starts-with? p "js/") (not= ls (js-caps p)))]
                    (str "js-effects disagrees with the kernel's by-name arm " p)))))))


;; ── rows as record lines, and the records check (unit 4 steps 3 and 9; U4-capabilities.md §2.3) ─────────────────────
;; The compiler writes a definition's row into its record after unit 1's `type` line; these are the lines, their
;; reading, and the check that a records tree's lines recompute. Toolchain code: it reads records, never the compiler.
;; The lines are not provenance lines (records.vs `provenance` leaves out only layout, minter and order), so they are
;; inside `record-digest`: a changed row moves every dependent's stamp even when no code byte changed.

(defn record-ns
  "the namespace a record name's caps are judged under. A name written as an encoded symbol (a leading \\x01 — the
   vendored eve records' `name \\x01vaeve.core/assoc`) is the same namespace as its plain spelling"
  [nm]
  (let [nm (if (and (seq nm) (= 1 (.charCodeAt nm 0))) (subs nm 1) nm)
        i (str/index-of nm "/")]
    (if (and i (> i 0)) (subs nm 0 i) "vs.core")))

(defn library-of
  "the library owning namespace ns in bundle (the longest :namespaces entry that equals ns or is a dotted prefix of it)"
  [bundle ns]
  (let [hits (for [[lib m] bundle n (:namespaces m)
                   :when (or (= n ns) (str/starts-with? ns (str n ".")))]
               [(count n) lib])]
    (when (seq hits) (second (last (sort hits))))))

(defn- cons-text [l] (if (keyword? l) (subs (str l) 1) (str l)))

(defn record-lines
  "the record text of a row {:caps #{cap} :direct {cap host-name} :path {cap [qname … host-name]} :cons #{label}
   :ceiling c}: `caps` always (bare when the row is empty), then one `caps-direct <cap> <host-name>` for each cap the
   definition's own code reaches by a call (not through a callee), one `caps-path <cap> <qname> … <host-name>` for
   each cap with a path, `cons` when the row holds a constraint label, and `ceiling` only for a declared ceiling.
   Caps sort by their text, so the same row is the same bytes"
  [row]
  (let [cs (sort (:caps row))]
    (str (str/join " " (cons "caps" cs)) "\n"
         (str/join (keep (fn [c] (when-let [h (get (:direct row) c)] (str "caps-direct " c " " h "\n"))) cs))
         (str/join (keep (fn [c] (let [p (get (:path row) c)] (when (seq p) (str "caps-path " c " " (str/join " " p) "\n")))) cs))
         (if (seq (:cons row)) (str "cons " (str/join " " (sort (map cons-text (:cons row)))) "\n") "")
         (if (some? (:ceiling row)) (str "ceiling " (pr-str (:ceiling row)) "\n") ""))))

(defn- words [l] (vec (remove (fn [t] (= t "")) (str/split l #" "))))

(defn record-row
  "the row a record's caps lines state (record-lines read back), or nil when the record has no `caps` line: one
   minted before unit 4's rows, stale"
  [text]
  (let [ls (if (nil? text) [] (str/split-lines text))]
    (when (some (fn [l] (or (= l "caps") (str/starts-with? l "caps "))) ls)
      (reduce (fn [row l]
                (let [ws (words l) k (first ws) r (vec (rest ws))]
                  (cond (= k "caps") (update row :caps into r)
                        (= k "caps-direct") (assoc-in row [:direct (first r)] (second r))
                        (= k "caps-path") (assoc-in row [:path (first r)] (vec (rest r)))
                        (= k "cons") (update row :cons into (map keyword r))
                        (= k "ceiling") (assoc row :ceiling (read-string (subs l 8)))
                        :else row)))
              {:caps #{} :direct {} :path {} :cons #{}} ls))))

(defn- record-leaf-names
  "the names a record's `leaf <role> <n> \"<text>\"` rows carry (release.vs record-leaves' reading)"
  [text]
  (set (keep (fn [l] (when (str/starts-with? l "leaf ")
                       (let [i (str/index-of l "\"") j (str/last-index-of l "\"")]
                         (when (and i j (< i j)) (subs l (inc i) j)))))
             (if (nil? text) [] (str/split-lines text)))))

(defn- callee-of
  "the record name a deps line names in recs: as written, else under vs.core/ (release.vs resolve-callee's rule)"
  [recs n]
  (cond (contains? recs n) n
        (contains? recs (str "vs.core/" n)) (str "vs.core/" n)
        :else nil))

(defn- set-line [s] (str "#{" (str/join " " (map pr-str (sort s))) "}"))

(defn- close-paths
  "{record {cap path}}: each record's direct {cap path} joined with its callees' (deps resolved in recs) to a fixed
   point over the callee closure, each cap keeping the first path that reached it (release.vs reach's worklist)"
  [recs names direct]
  (let [callees (reduce (fn [m n] (assoc m n (vec (distinct (remove (fn [x] (= x n)) (keep (fn [x] (callee-of recs x)) (:deps (get recs n))))))))
                        {} names)
        callers (reduce (fn [m [n cs]] (reduce (fn [m x] (update m x (fnil conj []) n)) m cs)) {} callees)]
    (loop [st direct todo names queued (set names)]
      (if (empty? todo)
        st
        (let [n (peek todo) todo (pop todo) queued (disj queued n)
              cur (get st n)
              nxt (reduce (fn [a cn]
                            (reduce (fn [a [k p]] (if (contains? a k) a (assoc a k (vec (cons n p)))))
                                    a (get st cn)))
                          cur (get callees n))]
          (if (= (count nxt) (count cur))
            (recur st todo queued)
            (let [up (remove queued (get callers n))]
              (recur (assoc st n nxt) (into todo up) (into queued up)))))))))

(defn- claimed-rows
  "{record row} of recs' caps lines; refuses a record with no caps line (:caps/stale), never reading it as pure"
  [recs names]
  (reduce (fn [m n]
            (let [row (record-row (:record (get recs n)))]
              (when (nil? row)
                (fail :caps/stale (str "CAP REFUSED: record " n " has no caps line (minted before unit 4's rows: stale, re-mint it)") {:record n}))
              (assoc m n row)))
          {} names))

(defn check-rows!
  "check a records tree's caps lines (recs: release.vs image-records' map, {name {:record text :deps [callee …]}})
   against what they recompute to, and each record's row against its library's caps in bundle. Refuses, throwing:
   - a record with no `caps` line (:caps/stale);
   - a `caps-direct <cap> <host-name>` whose host name is no leaf of the record, or does not reach that cap
     (`label-of`; an unknown strict host name is refused there);
   - a `caps` line that is not the record's own caps-direct caps joined with its callees' (deps), over the callee
     closure to a fixed point, naming the first path that reaches each cap it leaves out (:caps/row);
   - a cap outside the library's caps, or a record whose namespace no library owns (:release/cap-refused).
   The `caps-path` lines are not compared: a path is the first one found, so two honest compiles can write two.
   Returns {:checked n}"
  [recs bundle]
  (let [names (vec (sort (keys recs)))
        claimed (claimed-rows recs names)
        direct (reduce (fn [m n]
                         (let [lv (record-leaf-names (:record (get recs n)))]
                           (assoc m n (reduce (fn [acc [c h]]
                                                (when-not (contains? lv h)
                                                  (fail :caps/row (str "CAP REFUSED: record " n " has caps-direct " c " " h ", a name the record does not import") {:record n :name h}))
                                                (when-not (contains? (or (label-of h) #{}) c)
                                                  (fail :caps/row (str "CAP REFUSED: record " n " has caps-direct " c " " h ", and " h " does not reach " c) {:record n :name h}))
                                                (assoc acc c [n h]))
                                              {} (:direct (get claimed n))))))
                       {} names)
        final (close-paths recs names direct)]
    (doseq [n names]
      (let [have (:caps (get claimed n)) paths (get final n) want (set (keys paths))]
        (when-not (= have want)
          (let [under (sort (remove (fn [c] (contains? have c)) want))
                over (sort (remove (fn [c] (contains? want c)) have))]
            (fail :caps/row (str "CAP REFUSED: record " n " claims caps " (set-line have) " and recomputes " (set-line want)
                                 (str/join (map (fn [c] (str "; it reaches " c " by " (str/join " -> " (get paths c)))) under))
                                 (if (seq over) (str "; it reaches none of " (set-line over)) ""))
                  {:record n :claimed have :recomputed want})))))
    (doseq [n names]
      (let [lib (library-of bundle (record-ns n)) m (get bundle lib) paths (get final n)]
        (when (nil? lib)
          (fail :release/cap-refused (str "CAP REFUSED: record " n ": its namespace " (record-ns n) " is owned by no library in the caps set") {:record n}))
        (doseq [c (sort (:caps (get claimed n)))]
          (when-not (contains? (:caps m) c)
            (fail :release/cap-refused (str "CAP REFUSED: record " n " (library " lib ") reaches " c " outside its caps; path "
                                            (str/join " -> " (get paths c)))
                  {:record n :library lib :capability c :path (get paths c)})))))
    {:checked (count names)}))

;; ── the wiring's rule (unit 4; written 2026-12-18, second wave the same day; NOT BUILT, NOT TESTED) ──────────────────
;; check-rows! refuses a record with no `caps` line, and release.vs also proves old release images, which carry none.
;; So the tree gates and the verdict call check-held-rows!: a record that CARRIES a caps line is held to it; a record
;; that carries none stays proven by name, as it was (release.vs reach over its leaves).
;;
;; What a line is held to (second wave). The first wave held a line to check-rows!'s equality: `caps` = the record's
;; caps-direct caps joined with its callees' over the closure of its deps. A correct build cannot write that line.
;; The line is written by the analyzer when the definition is reached (analyzer.vs caps-record-note!), from the rows
;; unit 3's table holds at that moment, and it is not written again:
;;   - a callee defined later in the file (behind a declare) has no row yet;
;;   - a callee minted in another session has none (unit 3's table is this compile's: no record reader);
;;   - a clojure.core callee is looked up under clojure.core/<name> and noted under vs.core/prog--<name>--<n>;
;;   - a deps line is not always a call: the minter's deps are the form's name rows, its typed-call callees and its
;;     cost callees (records.vs), so a macro compiled with, or a fn named as a value, is a dep the row never joined.
;; Each makes the line SMALLER than the closure recomputes, so the equality refused a correct re-minted tree at its
;; first such record. Both sides are lines of the same records (the caps lines against the caps-direct lines and
;; deps), re-minted together, so no order of builds makes them agree: only a minter that closes the rows over the
;; deps at the write could (U4-capabilities.md §3.3 names what that needs). check-held-rows! therefore holds a line
;; between the bounds every correct compile keeps:
;;   - its caps-direct claims are real (the host name is a leaf of the record and reaches the cap);
;;   - it claims at least its own caps-direct caps;
;;   - it claims no cap its deps closure cannot reach (the recomputed row is its upper bound), wherever that whole
;;     closure carries lines;
;;   - every cap it claims is within its library's caps.
;; A line that leaves out a callee's cap is not refused here. The record's reach is still proven without the lines,
;; by name (release.vs reach / verdict / records-findings run beside this), and release.vs cut-delta no longer takes
;; an unwidened line as proof that a touched record's reach did not grow. check-rows! keeps the equality: it is the
;; rule for rows a closing minter writes (test/vs/u4_labels_test.vs pins it over hand-closed records).

(defn- held? [r] (let [t (:record r)] (and (some? t) (str/includes? t "caps") (some? (record-row t)))))

(defn- held-direct
  "check-rows!'s direct claims over names: {record {cap [record host-name]}}; refuses a caps-direct whose host name is
   no leaf of the record or does not reach the cap"
  [recs names claimed]
  (reduce (fn [m n]
            (let [lv (record-leaf-names (:record (get recs n)))]
              (assoc m n (reduce (fn [acc [c h]]
                                   (when-not (contains? lv h)
                                     (fail :caps/row (str "CAP REFUSED: record " n " has caps-direct " c " " h ", a name the record does not import") {:record n :name h}))
                                   (when-not (contains? (or (label-of h) #{}) c)
                                     (fail :caps/row (str "CAP REFUSED: record " n " has caps-direct " c " " h ", and " h " does not reach " c) {:record n :name h}))
                                   (assoc acc c [n h]))
                                 {} (:direct (get claimed n))))))
          {} names))

(defn check-held-rows!
  "the caps lines of `names` (default: every record of recs) held to the bounds above. recs is the whole image:
   callees resolve in it, and a line's upper bound is recomputed over its whole callee closure there. Throws :caps/row
   (a caps-direct claim that is not real; a line that leaves out its own caps-direct cap; a line that claims a cap its
   closure does not reach) and :release/cap-refused (a cap outside the library's caps; a namespace no library owns).
   Returns {:checked <records held to a line> :bare <records of names with no line>}"
  ([recs bundle] (check-held-rows! recs bundle (keys recs)))
  ([recs bundle names0]
   (let [all (vec (sort names0))
         names (vec (filter (fn [n] (held? (get recs n))) all))]
     (if (empty? names)
       {:checked 0 :bare (count all)}
       (let [callees (fn [n] (distinct (remove (fn [x] (= x n)) (keep (fn [x] (callee-of recs x)) (:deps (get recs n))))))
             ;; names and every record their deps reach in recs
             sub (loop [todo names seen (set names)]
                   (if (empty? todo)
                     seen
                     (let [n (peek todo) up (remove seen (callees n))]
                       (recur (into (pop todo) up) (into seen up)))))
             held (vec (sort (filter (fn [n] (held? (get recs n))) sub)))
             heldm (select-keys recs held)
             claimed (claimed-rows heldm held)
             ;; a callee's caps-direct lines are read as written; the lines of names are checked (held-direct throws)
             direct (merge (reduce (fn [m n] (assoc m n (reduce (fn [acc [c h]] (assoc acc c [n h])) {} (:direct (get claimed n))))) {} held)
                           (held-direct heldm names claimed))
             final (close-paths heldm held direct)
             ;; open: a record whose callee closure leaves the held set (a record with no line), so its line may
             ;; rightly hold more than the held closure recomputes
             open0 (set (filter (fn [n] (some (fn [c] (not (contains? heldm c))) (callees n))) held))
             open (loop [o open0]
                    (let [o2 (into o (filter (fn [n] (and (not (contains? o n)) (some (fn [c] (contains? o c)) (callees n)))) held))]
                      (if (= (count o2) (count o)) o (recur o2))))]
         (doseq [n names]
           (let [have (:caps (get claimed n))
                 own (get direct n)
                 paths (get final n)
                 want (set (keys paths))
                 under (sort (remove (fn [c] (contains? have c)) (keys own)))
                 over (if (contains? open n) [] (sort (remove (fn [c] (contains? want c)) have)))]
             (when (seq under)
               (fail :caps/row (str "CAP REFUSED: record " n " claims caps " (set-line have) " and leaves out its own"
                                    (str/join (map (fn [c] (str " caps-direct " c " " (second (get own c)))) under)))
                     {:record n :claimed have :direct (set (keys own))}))
             (when (seq over)
               (fail :caps/row (str "CAP REFUSED: record " n " claims caps " (set-line have) " and its deps reach " (set-line want)
                                    "; it reaches none of " (set-line over))
                     {:record n :claimed have :recomputed want}))))
         (doseq [n names]
           (let [lib (library-of bundle (record-ns n)) m (get bundle lib) paths (get final n)]
             (when (nil? lib)
               (fail :release/cap-refused (str "CAP REFUSED: record " n ": its namespace " (record-ns n) " is owned by no library in the caps set") {:record n}))
             (doseq [c (sort (:caps (get claimed n)))]
               (when-not (contains? (:caps m) c)
                 (fail :release/cap-refused (str "CAP REFUSED: record " n " (library " lib ") reaches " c " outside its caps; path "
                                                 (str/join " -> " (get paths c)))
                       {:record n :library lib :capability c :path (get paths c)})))))
         {:checked (count names) :bare (- (count all) (count names))})))))


;; ── a dependency jar, untrusted (unit 4 step 10; U4-capabilities.md §2.10; release-model G8) ──────────────────────
;; A dependency's caps are recomputed from its own records, never believed. In this mode every leaf or deps line that
;; spells a host-bound name counts as a call: a string constant spelled like one over-approximates, nothing under-.

(defn- jar-records
  "{record-name {:record text :deps [callee …]}} of a jar's entries (every <dir>/record, with <dir>/deps)"
  [ents]
  (into {} (keep (fn [[k v]]
                   (when (and (str/ends-with? k "/record") (not (str/starts-with? k "META-INF/")))
                     (let [d (subs k 0 (- (count k) 7))
                           nm (or (some (fn [l] (when (str/starts-with? l "name ") (subs l 5))) (str/split-lines v)) d)]
                       [nm {:record v :deps (vec (remove (fn [l] (= l "")) (str/split-lines (or (get ents (str d "/deps")) ""))))}])))
                 ents)))

(defn- untrusted-direct
  "{cap [record name]} of every leaf and deps name of a record that reaches a registry capability (label-of)"
  [n r]
  (reduce (fn [acc nm]
            (reduce (fn [a l] (if (and (string? l) (not (contains? a l))) (assoc a l [n nm]) a))
                    acc (or (label-of nm) #{})))
          {} (distinct (concat (sort (record-leaf-names (:record r))) (:deps r)))))

(defn check-jar!
  "recompute a dependency jar's reach from its own records and refuse it when anything understates it:
   - a record with no caps line (:caps/stale);
   - a record whose caps line leaves out a cap its own leaves reach, then one that leaves out a cap its callees reach
     (:caps/row, naming the record, the cap and the path);
   - META-INF/vs/caps.edn's :vs set leaving out a cap the records reach (:caps/jar-understates);
   - a reach outside the consumer's budget, a set of registry names (:caps/over-budget).
   Returns {:label :caps #{the jar's recomputed reach} :reach {record #{cap}}}"
  [jar-bytes budget]
  (let [ents (jar/jar-entries jar-bytes)
        mtext (get ents "META-INF/vs/caps.edn")
        _ (when (nil? mtext) (fail :caps/jar-understates "CAP REFUSED: the jar has no META-INF/vs/caps.edn" {}))
        manifest (read-string mtext)
        label (:label manifest)
        recs (jar-records ents)
        names (vec (sort (keys recs)))
        claimed (claimed-rows recs names)
        direct (reduce (fn [m n] (assoc m n (untrusted-direct n (get recs n)))) {} names)
        under (fn [n paths]
                (let [have (:caps (get claimed n))]
                  (doseq [k (sort (keys paths))]
                    (when-not (contains? have k)
                      (fail :caps/row (str "CAP REFUSED: record " n " claims caps " (set-line have) " and reaches " k " by "
                                           (str/join " -> " (get paths k)) " (jar " label ", untrusted: every host-name leaf counts)")
                            {:record n :capability k :path (get paths k)})))))
        _ (doseq [n names] (under n (get direct n)))
        final (close-paths recs names direct)
        _ (doseq [n names] (under n (get final n)))
        first-path (fn [k] (some (fn [n] (get-in final [n k])) names))
        reach (reduce (fn [a n] (into a (keys (get final n)))) #{} names)
        stated (set (get-in manifest [:caps :vs]))]
    (doseq [k (sort reach)]
      (when-not (contains? stated k)
        (fail :caps/jar-understates (str "CAP REFUSED: jar " label " META-INF/vs/caps.edn states :vs " (set-line stated)
                                         " and its records reach " k " by " (str/join " -> " (first-path k)))
              {:label label :capability k :path (first-path k)})))
    (doseq [k (sort reach)]
      (when-not (contains? (set budget) k)
        (fail :caps/over-budget (str "CAP REFUSED: dependency " label " reaches " k ", outside the consumer's budget "
                                     (set-line budget) "; path " (str/join " -> " (first-path k)))
              {:label label :capability k :path (first-path k)})))
    {:label label :caps reach :reach (into {} (map (fn [n] [n (set (keys (get final n)))]) names))}))

(defn jar-leaf-checked
  "a dependency jar's leaf fact, taken only after check-jar! has recomputed its reach (unit 4 step 10): the entry the
   consumer side uses in place of build-model/jar-leaf alone. build-model cannot require this namespace (caps requires
   build-jar, which requires build-model), so the check sits here, in front of jar-leaf, and a jar the check refuses
   never becomes a leaf. The leaf is jar-leaf's own result, so its :caps is the manifest's sets (each already shown to
   cover the recomputed reach, and inside the budget); the recomputed reach comes back beside it as :reach.
   Only the :vs leg is recomputed: another leg's set is the manifest's, as before.
   [jar-bytes budget] -> {:label :caps {sister #{...}} :sha256 :reach #{...}}"
  [jar-bytes budget]
  (let [checked (check-jar! jar-bytes budget)
        proof {:label (:label checked)
               :caps (:caps (jar/jar-caps jar-bytes))
               :sha256 (jar/jar-digest jar-bytes)
               :cap-verdict {:ok true :records (count (:reach checked)) :modules 0}}
        leaf (model/jar-leaf proof)]
    (assoc leaf :reach (:caps checked))))


;; ── the compile's copy of the table (unit 4 step 3; U4-capabilities.md §3.2) ────────────────────────────────────────
;; analyzer.vs requires nothing, so the compile cannot call this namespace. It carries the
;; table as a generated block, between ;; BEGIN CAPS-LABELS and ;; END CAPS-LABELS, that toolchain/caps-table.vs
;; writes and checks from these tables (the KERNEL-TABLE block's rule): a row is ["\nname" "label,label"], sorted, a
;; constraint label written with its leading colon. Each name is keyed with a leading newline (compile-key), and the
;; analyzer's readers key the spelling they look up the same way: a string constant of a record is a leaf the record
;; proof reads as a name (release.vs record-leaves), so a row spelling js/fetch, wasi/fd-ready? or eval bare would
;; make the analyzer's own records reach, or be refused for, what the row only describes (tier 1 2026-12-14: 735
;; findings, every one through these rows). No host name, prefix or dynamic name starts with a newline.

(defn compile-key
  "the spelling a CAPS-LABELS row keys `nm` by, and the analyzer's readers look `nm` up by: a leading newline"
  [nm]
  (str "\n" nm))

(defn- labels-csv [ls] (str/join "," (sort (map (fn [l] (if (keyword? l) (str l) l)) ls))))

(defn compile-label-rows
  "[[name labels] …] of every host-bound name and vs.cap protocol method that carries a label, by name"
  []
  (vec (sort-by first (keep (fn [[nm ls]] (when (seq ls) [nm (labels-csv ls)]))
                            (merge-with into host-vars protocol-label-table)))))

(defn compile-prefix-rows
  "[[prefix labels] …]: the by-name prefixes the kernel serves and the js/ arms, in js-effects' order after them"
  []
  (vec (concat (map (fn [[p ls]] [p (labels-csv ls)]) (sort-by first kernel-prefix-name-labels))
               (map (fn [[p ls]] [p (labels-csv ls)]) js-effects))))

(defn compile-frame-rows
  "[[family labels] …] of build-proof's frame-caps, by family"
  []
  (vec (sort-by first (map (fn [[f ls]] [f (labels-csv ls)]) proof/frame-caps))))

(defn- rows-def [nm rows]
  (str "(def " nm "\n  ["
       (str/join "\n   " (map (fn [[k v]] (str "[" (pr-str (compile-key k)) " " (pr-str v) "]")) rows))
       "])\n"))

(defn compile-label-text
  "the body of analyzer.vs's CAPS-LABELS block"
  []
  (str ";; generated by bin/vs run toolchain/caps-table.vs write from vs.toolchain.caps; do not edit by hand\n"
       (rows-def "caps-label-rows" (compile-label-rows))
       (rows-def "caps-label-prefixes" (compile-prefix-rows))
       (rows-def "caps-frame-rows" (compile-frame-rows))))
