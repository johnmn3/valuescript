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
            [vs.main.fs :as fs]
            [vs.repl.eval :as ev]
            [vs.repl.session :as rs]))

(def ^:private checking? (atom false))       ;; the forms are being checked, none has run
(def ^:private wants (atom []))

(defn- err! [s] (binding [*out* *err*] (print s) (flush)))
(defn- mark! [what text] (err! (str (char 1) "vs-" what " " (str/replace text "\n" " ") "\n")))

(def ^:private leaving "the code the line ends with, once it does" (atom nil))
(defn- leave!
  "ends the process. An exit unwinds to the program's driver as a trip does, and the session's catch-all takes a trip for a form's
   result: run! reads `leaving` and lets it go on. MEASURED before (2026-12-25): `(System/exit 3)` said its 3, then was handed on
   as something this evaluator has not got"
  [code]
  (reset! leaving code)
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

(defn- threw!
  "an uncaught throw, as the compiled program's driver writes it (program_runtime.vs leg!trip: 160 bytes, no control byte)"
  [k v]
  (let [s (str "throw " (cond (nil? v) "nil"
                              ;; an alias nobody made (vs.repl.eval refuse!): the exception the compiled program raises there
                              (:vs.repl/refused (ex-data v)) (str "java.lang.RuntimeException: " (ex-message v))
                              :else (str v)))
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
   (vs.repl.classes), for what a method no carried class has may still be"
  [root]
  (reset! elsewhere
          (reduce (fn [a e] (if (ev/absent-class? (nth e 0))
                              (into a (map second (re-seq #"\"([A-Za-z]\w*)\"" (or (fs/read-text (nth e 1)) ""))))
                              a))
                  #{} (class-files (str root "/src/java") "java")))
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
    (refused! stage msg)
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

(defn- check!
  "reads the forms' meaning without running one -> :go, or :stop when a form (a macro's definition, an `ns`, a library of the
   user's) decides what the later ones mean: those are met as they run"
  [forms]
  (loop [i 0]
    (if (< i (count forms))
      (let [f (nth forms i)
            c (vs.core/rt-try-any (fn [] (ev/form-val f)))
            _ (when (rs/caught? c) (unreadable! 1 (refusal c)))
            h (rs/head-name c)
            r (cond
                (= h "do") (check! (mapv (fn [x] (nth (rs/read-forms (rs/form-text x)) 0)) (rest c)))
                (only-names? c) (do (rs/eval-form f) :go)
                (or (= h "ns") (= h "in-ns") (= h "defmacro") (= h "doc") (contains? name-heads h) (str/starts-with? (str h) "load")) :stop
                :else (let [n (vs.core/rt-try-any (fn [] (rs/analyze f)))]
                        (if (rs/caught? n) (unreadable! 2 (refusal n)) (do (ev/cnode n) :go))))]
        (if (= r :stop) :stop (recur (inc i))))
      :go)))

;; ── the run ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn run!
  "the forms of `text`, in order -> the last one's value. Ends the process itself on anything else (above). What the line prints
   goes to the program's own *out* as it is printed, so that it stands in order with what the runtime prints itself (MEASURED
   while it was kept to the end: `(do (println \"a\") (time 1))` showed the time first); the launcher keeps it, and shows none of
   a run that is handed on"
  [text]
  (let [forms (vs.core/rt-try-any (fn [] (vs.reader/read-string-all text nil)))]
    (when (rs/caught? forms) (unreadable! 1 (refusal forms)))
    (rs/fresh-context! nil)
    (swap! ev/vocab assoc "System/exit" exit! "java.lang.System/exit" exit!)
    (reset! ev/lacking meet)
    (reset! checking? true)
    (let [g @ev/globals]
      (rs/predeclare! forms)
      (check! forms)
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
            (and (:trip r) @leaving) (System/exit @leaving)
            (:trip r) (hand-on! (str (:exception r)))
            :else (threw! i (:exception r))))
        v))))
