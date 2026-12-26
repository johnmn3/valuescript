(ns vs.repl.line
  "vs.repl.line — one `vs -e` line in the evaluator that stands ready: toolchain/eval-any.vs, the image an install prepares.

   WHAT IT ANSWERS IS THE LINE'S ANSWER (2026-12-25). Before, any failure here was no answer: exit 75, nothing said, and the
   launcher compiled the whole line and ran it again. MEASURED: `vs -e '(/ 1 0)'` took minutes to say so, and
   `(do (spit \"f\" \"x\" :append true) (throw (ex-info \"x\" {})))` wrote its line twice. Now
     - a line the reader or the analyzer refuses is refused at once, in the builder's words and with its exit code: `X 1 …` /
       `X 2 …`, 75. All its forms are read and analyzed before the first one runs, as the compiled program's are;
     - a line that throws prints what it printed and `RUN-TRIP form <k> throw <value>`, exit 1;
     - a line that needs something this evaluator has not got (a runtime row, a host class, a kind of form) is handed on, and
       only while nothing has left the process: the need is written to stderr behind a byte no text starts with, and the exit
       is 75. The loader says beside it whether the run had an effect outside itself (vs-load.c VS_EFFECT); with one, the
       launcher does not run the line again but says the fault is vs's (vs.c line_verdict)." {:vs/lang true}
  (:require [System :as System]
            [clojure.string :as str]
            [vs.interop]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]
            [vs.repl.eval :as ev]
            [vs.repl.read :as rr]
            [vs.repl.session :as rs]))

(def ^:private checking? (atom false))       ;; the forms are being checked, none has run
(def ^:private wants (atom []))

(defn- err! [s] (binding [*out* *err*] (print s) (flush)))
(defn- mark! [what text] (err! (str (char 1) "vs-" what " " (str/replace text "\n" " ") "\n")))

(defn- leave!
  "ends the process. An exit unwinds to the program's driver as a trip does, and the session's catch-all takes a trip for a form's
   result: run! and eval-text read rs/leaving and let it go on. MEASURED before (2026-12-25): `(System/exit 3)` said its 3,
   then was handed on as something this evaluator has not got"
  [code]
  (reset! rs/leaving code)
  (System/exit code))

(defn hand-on!
  "ends the run: the line needs `what`, which this evaluator has not got. From any depth, past every try of the line's"
  [what]
  (mark! "wants" what)
  (leave! 75))

(defn- end!
  "the line's own end, and what it says on stderr"
  [how text code]
  (mark! how (str code))
  (err! text)
  (leave! code))

(defn- refused!
  "the compiler's refusal; its program would not have run at all, so the launcher shows nothing the line printed"
  [stage msg]
  (end! "refused" (str "X " stage " 0 " (vs.core/rt-memory-pages) " " msg "\n") 75))

(defn- exit!
  "`(System/exit n)` in a line: its own end; a REPL has none (its process is not the line's)"
  [code]
  (end! "ended" "" code))

;; ── a library that is nowhere ───────────────────────────────────────────────────────────────────────────────

(def ^:private line-text (atom ""))
(def ^:private gone (atom nil))   ;; the last library a require did not find anywhere: [its name, what the require threw]

(defn- carried?
  "whether the compiler serves the namespace nm without a source file: a row of its symbol table `t` is of that namespace, or is a
   core member that stands for one of its names (vs.main.compose art-has-ns?, core-serves-ns?)"
  [t nm]
  (or (and (not (neg? (.indexOf t (str nm "/")))) (contains? (set (c/symtab-namespaces t)) nm))
      (not (neg? (.indexOf t (str "prog--" (str/replace nm "." "-") "--"))))))

(defn- plain?
  "whether the line requires the library nm outside every try, by its name: what the compiler reads before the program runs"
  [nm]
  (let [t @line-text]
    (and (some (fn [x] (= x nm)) (concat (rd/requires t "clj") (rd/top-level-requires t)))
         (not (some (fn [x] (= x nm)) (rd/guarded t "clj"))))))

(defn- nowhere
  "what a require of the library nm throws when it is certain that nobody has one: the compiler, by its own rule for its roots
   (vs.main.compose lib-path), finds no file and carries none, the line gives no coordinates to fetch one by, and the caller's
   folder has no file of that name. nil in every other case: the line is handed on, as for anything this evaluator lacks.
   MEASURED before (2026-12-25): `(try (require 'no.such.lib) (catch Throwable e :threw))` was handed on, and the compiled
   program said its :threw after minutes"
  [nm]
  (let [root (or (System/getenv "VSROOT") "")
        pwd (or (System/getenv "PWD") "")
        t (if (= root "") nil (fs/read-text (str root "/src/vs/kernel/wasm/valuescript.symtab")))
        rel (c/ns-rel nm)
        ctx (c/context root pwd (reduce (fn [m k] (assoc m k (System/getenv k))) {}
                                        ["VS_SOURCE_DIR" "VS_CLJ_ROOTS" "VS_GIT_ROOTS" "VS_CLJS_ROOTS" "VS_LIB_ROOTS" "VS_EVE_ROOT"]))]
    (when (and (string? t) (not= pwd "")
               (or (empty? @rs/loading) (not (plain? (first @rs/loading))))   ;; else the compiler refuses the line, and says so
               (not (or (contains? #{"clojure.test" "vs.wasm" "eve"} nm) (str/starts-with? nm "eve.")))
               (not (some (fn [k] (str/includes? @line-text k)) [":npm/" ":git/" ":mvn/" ":local/"]))
               (nil? (c/lib-path ctx nm))
               (not (carried? t nm))
               (not (some (fn [x] (fs/file? (str pwd "/" rel x))) [".vs" ".clj" ".cljc" ".cljs"])))
      ;; the words a compiled program's require throws there (analyzer.vs ns-op-unlocated), Clojure's
      (let [e (vs.core/prog-h-throwable "java.io.FileNotFoundException"
                                        (str "Could not locate " rel "__init.class, " rel ".clj or " rel ".cljc on classpath."))]
        (reset! gone [nm (str e)])
        e))))

(defn- unlocated
  "the compiler's refusal of a line that requires, outside every try, a library that is nowhere (vs.main.build missing-ns-row), when
   that is what the uncaught v says; nil otherwise: a require in a try, or of a name made as the line runs, throws as it runs"
  [v]
  (let [[nm said] (or @gone [nil nil])]
    (when (and nm (= said (str v)) (plain? nm))
      (let [rel (c/ns-rel nm)]
        (str "X 2 0 0 Could not locate " rel ".vs, " rel ".clj, " rel ".cljc or " rel
             ".cljs on the library roots: no source for namespace " nm " (required by e.vs)\n")))))

(defn- threw!
  "an uncaught throw, as the compiled program's driver writes it (program_runtime.vs leg!trip: 160 bytes, no control byte)"
  [k v]
  (when-let [r (unlocated v)] (end! "refused" r 75))
  (let [v (if (:vs.repl/refused (ex-data v))    ;; an alias nobody made (vs.repl.eval refuse!): what the compiled program raises there
            (vs.core/prog-h-throwable "java.lang.RuntimeException" (ex-message v))
            v)
        ;; a throwable as it is printed, any other value as `str` has it: `throw #error {  :cause "Divide by zero" …`, `throw boom`
        s (str "throw " (cond (nil? v) "nil" (vs.core/prog-h-catch? "java.lang.Throwable" v) (pr-str v) :else (str v)))
        s (if (> (.-length s) 160) (.slice s 0 160) s)]
    (end! "ended" (str "RUN-TRIP form " k " " (str/replace s #"[\x00-\x1f]" " ") "\n") 1)))

;; ── what an evaluator may lack ──────────────────────────────────────────────────────────────────────────────

(def ^:private elsewhere (atom nil))   ;; the quoted words of the host classes left out: their methods' names, and more

(defn- class-files [dir pkg]
  (mapcat (fn [n]
            (cond (str/ends-with? n ".vs") [[(str pkg "." (.slice n 0 (- (.-length n) 3))) (str dir "/" n)]]
                  (str/includes? n ".") nil
                  :else (class-files (str dir "/" n) (str pkg "." n))))
          (or (fs/list-names dir) [])))

(defn note-classes!
  "once, when the evaluator is made: reads the host classes of the tree at `root` that this evaluator does not carry
   (vs.repl.classes), for what a method no carried class has may still be; and gives the core's own vars their functions"
  [root]
  (reset! elsewhere
          (reduce (fn [a e] (if (ev/absent-class? (nth e 0))
                              (into a (map second (re-seq #"\"([A-Za-z]\w*)\"" (or (fs/read-text (nth e 1)) ""))))
                              a))
                  #{} (class-files (str root "/src/java") "java")))
  (ev/root-core-vars!)
  nil)

;; java.lang.Object's and Throwable's (vs.interop object-method), and String's .indexOf / .lastIndexOf, which the analyzer lowers
;; to the runtime's own with the reflective call in the arm for another receiver: known here, met where that arm runs
(def ^:private object-methods
  #{"getClass" "equals" "hashCode" "toString" "getMessage" "getLocalizedMessage" "getCause" "indexOf" "lastIndexOf"})

(defn- method-here? [m]
  (or (contains? object-methods m)
      (some (fn [e] (contains? (get (val e) :methods) m)) @vs.interop/registry)))

(defn- user-name?
  "whether nm is a name the line itself gives (a declare, a def further on): it has no value yet, and that is the line's own"
  [nm]
  (let [[nsp base] (ev/split-name nm)
        c (get @rs/namespaces (or nsp (ev/current-ns)))]
    (and (some? c) (vs.analyzer-scope/nsc-defs-has? c base))))

(defn- placed
  "the reader's message with the place it stopped at, line and byte, as the compiler says it (boot.wat's stage 1): behind the
   line's last newline for a text that ends too early, else the closer that closes nothing"
  [msg]
  (let [t (str @line-text) s (if (str/ends-with? t "\n") t (str t "\n"))     ;; the launcher's text of a line ends in one
        i (if (str/includes? msg "EOF") (count s) (rr/stray s))]
    (if (nil? i)
      msg
      (let [b (subs s 0 i)]
        (str msg " (line " (inc (- (count b) (count (str/replace b "\n" "")))) ", col " (- i (.lastIndexOf b "\n")) ")")))))

(defn- unreadable!
  "the reader or the analyzer refused the line. In the words measured as the compiled program's, that is the line's answer
   (2026-12-25: an unbalanced line, a plain name nobody gives, a malformed special form: 2.5-4 s there); any other
   refusal — a qualified name, a tag, a duplicate key: no answer there in 14 s — is the compiler's to give"
  [stage msg]
  (if (if (= stage 1)
        (or (str/includes? msg "EOF") (str/includes? msg "Unmatched delimiter"))
        (or (some? (re-matches #"Unable to resolve symbol: [^/.]+ in this context" msg))
            (let [m (re-matches #"vs-analyze: unsupported form (\S+)( .*)?" msg)]
              (and (some? m) (contains? rs/special-heads (nth m 1))))))
    (refused! stage (if (= stage 1) (placed msg) msg))
    (hand-on! (str "the compiler's word on \"" msg "\""))))

(defn- lacks?
  "whether what the evaluator meets — a :name with no value, a :class, a :method, a kind of form (:op) — is a thing it lacks"
  [kind what]
  (cond
    (= kind :name) (not (user-name? what))
    (= kind :class) (ev/absent-class? what)
    ;; a method no class of the tree has is the line's own mistake: it runs, and throws what the compiled program throws
    (= kind :method) (and (not (method-here? what)) (or (nil? @elsewhere) (contains? @elsewhere what)))
    :else true))

(defn- meet [kind what]
  (when (lacks? kind what)
    (if (and @checking? (not= kind :lack)) (swap! wants conj (str what)) (hand-on! (str what)))))

;; ── the check before the first form runs ────────────────────────────────────────────────────────────────────

(def ^:private name-heads #{"require" "use" "import" "refer" "alias"})

(defn- only-names?
  "a form that only gives names to what the evaluator carries: `(require '[clojure.string :as str])`, an import. Done in the
   check too, so the forms after it are analyzed with its names; done again it changes nothing"
  [v]
  (let [h (rs/head-name v)
        q (fn [a] (if (and (seq? a) (= (rs/head-name a) "quote")) (second a) nil))]
    (cond
      (= h "import") true
      (or (= h "refer") (= h "alias")) true
      (contains? name-heads h) (every? (fn [a] (or (keyword? a)
                                                   (let [s (q a)]
                                                     (and (or (symbol? s) (and (vector? s) (symbol? (first s))))
                                                          (rs/builtin-ns? (str (if (vector? s) (first s) s)))))))
                                       (rest v))
      :else false)))

(defn- message [e] (let [m (if (string? e) e (ex-message e))] (if (string? m) m (str e))))
(defn- refusal "the reader's or the analyzer's message for what it refused" [r] (message (vs.core/rt-thrown-value r)))

;; what may give names while the line runs, wherever in a form it stands. A form behind one is not refused, nor the line handed on
;; for it, before the run: it is read when its turn comes. MEASURED before (2026-12-26): `(eval '(defn g [x] (* x 2))) (g 4)` and
;; `(when true (use '[clojure.string :only [blank?]])) (blank? "")` were refused, "Unable to resolve symbol", exit 75, and `(eval
;; '(deftype R [a])) (.-a (R. 1))` handed on; the release before answered 8, true and 1 at once, Clojure's answers
(def ^:private namers #{"eval" "load-string" "load-file" "load-reader" "load" "intern" "use" "refer" "require" "import" "alias" "ns"
                        "in-ns" "defmacro" "ns-unmap" "ns-unalias" "remove-ns"})
(defn- holds? "whether the form v has a symbol of one of these names in it" [names v]
  (cond (symbol? v) (contains? names (name v))
        (map? v) (boolean (some (fn [e] (or (holds? names (key e)) (holds? names (val e)))) v))
        (coll? v) (boolean (some (fn [x] (holds? names x)) v))
        :else false))

(defn- check!
  "reads the forms' meaning without running one -> :go, or :stop when a form (a macro's definition, an `ns`, a library of the
   user's) decides what the later ones mean: those are met as they run. `named?`: a form before these may have given names"
  [forms named?]
  (loop [i 0 named? named?]
    (if (< i (count forms))
      (let [f (nth forms i)
            c (vs.core/rt-try-any (fn [] (ev/form-val f)))
            _ (when (rs/caught? c) (unreadable! 1 (refusal c)))
            h (rs/head-name c)
            r (cond
                (= h "do") (check! (mapv (fn [x] (nth (rs/read-forms (rs/form-text x)) 0)) (rest c)) named?)
                (only-names? c) (do (rs/eval-form f) :go)
                (or (= h "ns") (= h "in-ns") (holds? #{"defmacro"} c) (= h "doc") (contains? name-heads h) (str/starts-with? (str h) "load")) :stop
                :else (let [n (vs.core/rt-try-any (fn [] (rs/analyze f)))
                            w @wants]
                        (cond (rs/caught? n) (if named? :stop (unreadable! 2 (refusal n)))
                              (do (ev/cnode n) (and named? (not= w @wants))) (do (reset! wants w) :stop)
                              :else :go)))]
        (if (= r :stop) :stop (recur (inc i) (or named? (and (not (only-names? c)) (holds? namers c))))))
      :go)))

;; ── the run ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn run!
  "the forms of `text`, in order -> the last one's value. Ends the process itself on anything else (above). What the line prints
   goes to the program's own *out* as it is printed, so that it stands in order with what the runtime prints itself (MEASURED
   while it was kept to the end: `(do (println \"a\") (time 1))` showed the time first); the launcher keeps it, and shows none of
   a run that is handed on"
  [text]
  (reset! line-text text)
  (let [forms (vs.core/rt-try-any (fn [] (vs.reader/read-string-all text nil)))]
    (when (rs/caught? forms) (unreadable! 1 (refusal forms)))
    (rs/fresh-context! nil)
    (reset! rs/nowhere nowhere)
    (swap! ev/vocab assoc "System/exit" exit! "java.lang.System/exit" exit!)
    (reset! ev/lacking meet)
    (reset! ev/mirror-defs? true)    ;; the line's vars are the program's: `#'x`, ns-resolve, ns-publics, a var as a function
    (reset! checking? true)
    (let [g @ev/globals]
      (rs/predeclare! forms)
      (check! forms false)
      (reset! ev/globals g))
    (reset! checking? false)
    (when (seq @wants) (hand-on! (str/join ", " (distinct @wants))))
    (loop [i 0 v nil]
      (if (< i (count forms))
        (let [r (rs/eval-form (nth forms i))]
          (cond
            (nil? (:error r)) (recur (inc i) (:value r))
            (:read-error r) (unreadable! 1 (message (:exception r)))
            (= :analyze (:stage r)) (unreadable! 2 (message (:exception r)))
            (and (:trip r) (some? @rs/leaving)) (System/exit @rs/leaving)
            (:trip r) (hand-on! (str (:exception r)))
            :else (threw! i (:exception r))))
        v))))
