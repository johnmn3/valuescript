;; vs-test-timeout: 900
(ns e-line-answers-test
  "A `vs -e` LINE IS RUN ONCE, AND SAYS WHAT HAPPENED (2026-12-25). An evaluator that stands ready answers a line first
   (src/vs/repl/line.vs). Whatever stopped it — the line's own error as much as a name it lacks — was no answer to the
   launcher, which compiled the line and ran it again. MEASURED on the release before: `vs -e '(/ 1 0)'` had not said so after
   90 s; `(do (spit \"f\" \"x\" :append true) (throw (ex-info \"x\" {})))` wrote in the evaluator and tried again after 325 s;
   `(spit \"a.txt\" \"x\")` wrote /a.txt, not the working directory's; `#inst \"2020-01-01\"` printed nothing, exit 0.
   Every line here has to be back within BOUND-S seconds, far under the compile that would hide a second run."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def BOUND-S "an evaluated line measured under 0.1 s on a quiet machine, under 1 s at four times its load" 20)

(def packed? "an engine pack is installed in this tree (a developer's own engine build holds no evaluator to serve from)"
  (fs/directory? "src/engine/aot/prebuilt/eval-any"))

(def vs-path (fs/abs-file "bin/vs"))
(def dir (delay (fs/temp-dir (or (System/getenv "TMPDIR") "/tmp") "vs-e-lines")))
(defn- made [name] (let [d (str @dir "/" name)] (fs/mkdirs d) d))
(defn- drop-dir! [] (fs/rm-rf @dir))

(defn- answer
  "`vs -e line` run in directory `cwd` with a cache of this test's own: {:exit :out :raw :err}, :out trimmed; :exit :late after `bound` seconds"
  ([cwd line] (answer cwd line BOUND-S))
  ([cwd line bound]
   (let [top (made "log") out (str top "/out") err (str top "/err")
         id (h/proc-spawn [vs-path "-e" line]
                          {:session true :cwd cwd :in :null :out :file :out-file out :err :file :err-file err
                           :env {"XDG_CACHE_HOME" (made "cache") "PWD" cwd "VS_E_FORM" nil "VS_E_REST" nil}})
         clock (h/proc-spawn ["sleep" (str bound)] {:session true :in :null :out :null :err :null})
         done (h/proc-wait nil)
         late (= (:id done) clock)]
     (h/proc-kill (if late id clock) 9)
     (h/proc-wait (if late id clock))
     {:exit (if late :late (:exit done)) :out (str/trim (or (fs/read-text out) "")) :raw (or (fs/read-text out) "") :err (or (fs/read-text err) "")})))

(def raising
  "line -> [exit, what it had printed, how its message starts], the compiled program's own (released build, 2026-12-25; its form
   number counts the libraries' forms, a line's its own)"
  {"(/ 1 0)"                                     [1 "" "throw #error {  :cause \"Divide by zero\""]
   "(throw (ex-info \"x\" {:a 1}))"              [1 "" "throw #error {  :cause \"x\"  :data {:a 1}  :via  [{:type clojure.lang.ExceptionInfo"]
   "(nil 1)"                                     [1 "" "throw #error {  :cause nil  :via  [{:type java.lang.NullPointerException"]
   "(let [f 5] (f 1))"                           [1 "" "throw #error {  :cause \"5\"  :via  [{:type java.lang.ClassCastException"]
   "((fn [x] x))"                                [1 "" "throw #error {  :cause \"Wrong number of args (0) passed to a fn\"  :via  [{:type clojure.lang.ArityException"]
   "(nth [1 2] 9)"                               [1 "" "throw #error {  :cause \"nth: index out of bounds: 9\""]
   "(do (println \"start\") (throw \"boom\"))"   [1 "start" "throw boom"]
   "(assert (= 1 2))"                            [1 "" "throw #error {  :cause \"Assert failed: (= 1 2)\"  :via  [{:type java.lang.AssertionError"]
   "(foo 1)"                                     [75 "" "Unable to resolve symbol: foo in this context"]
   "(do (println 1) (foo 1))"                    [75 "" "Unable to resolve symbol: foo in this context"]
   "(let [a])"                                   [75 "" "vs-analyze: unsupported form let"]})

(deftest a-line-that-fails-says-so-at-once
  (when packed?
    (let [d (made "raise")]
      (doseq [[line [code out text]] raising]
        (testing line
          (let [a (answer d line)]
            (is (= [code out] [(:exit a) (:out a)]) (pr-str a))
            (is (str/includes? (:err a) text) (pr-str a)))))
      (testing "unbalanced"
        (let [a (answer d "(+ 1")]
          (is (= 75 (:exit a)) (pr-str a))
          (is (str/starts-with? (:err a) "X 1 0 ") (pr-str a)))))))

(def lacking "what the prepared evaluator meets only in the middle of the run: it has one thread" "(load-string \"(deref (future 1))\")")
(def once
  "a line that writes one x and then stops -> its exit"
  {"(do (spit \"n\" \"x\" :append true) (throw (ex-info \"x\" {})))" 1
   (str "(do (spit \"n\" \"x\" :append true) " lacking ")") 70
   (str "(do (def d (delay (spit \"n\" \"x\" :append true))) @d " lacking ")") 70
   (str "(do (let [a (agent 0)] (send a (fn [_] (spit \"n\" \"x\" :append true))) (await a)) " lacking ")") 70
   (str "(map (fn [_] (spit \"n\" \"x\" :append true) " lacking ") [1])") 70})   ;; as the answer is printed

(deftest nothing-is-done-twice
  (when packed?
    (loop [xs (seq once) i 0]
      (when xs
        (let [[line code] (first xs) d (made (str "once" i)) a (answer d line)]
          (testing line
            (is (= code (:exit a)) (pr-str a))
            (is (= "x" (fs/read-text (str d "/n"))) "one write, in the working directory")
            (when (= 70 code)
              (is (str/includes? (:err a) "this is a fault in vs") (pr-str a))
              (is (and (str/includes? (:err a) "future") (str/includes? (:err a) "vs run")) "names what is missing and the way on")))
          (recur (next xs) (inc i)))))))

(deftest a-line-the-evaluator-cannot-run-says-the-wait
  (when packed?
    (let [a (answer (made "wait") "(deref (future 41))" 10)]
      (is (str/includes? (:err a) "vs: compiling this line, which can take minutes: the ready evaluator has not got") (pr-str a)))))

(deftest a-tagged-value-is-printed
  (when packed?
    (let [d (made "tag")]
      (is (= "#inst \"2020-01-01T00:00:00.000-00:00\"" (:out (answer d "#inst \"2020-01-01\""))))
      (is (= "#uuid \"00000000-0000-0000-0000-000000000000\"" (:out (answer d "#uuid \"00000000-0000-0000-0000-000000000000\"")))))))

(def everyday
  "line -> [exit, what it prints]; a line's last value is shown by scripts/eval-render.vs, on the compiled route too: a string
   without quotes. The values are Clojure 1.12.0's, asked line by line (2026-12-25). MEASURED before (2026-12-25), the evaluator built from the released pair: the host classes'
   lines went to a compile of minutes; a record that is printed ended the run with exit 134, and `(map? r)` answered false; the
   alias in a try answered :threw; `(binding [*out* *err*] …)` was refused"
  {"(.toUpperCase \"abc\")"                                       [0 "ABC"]
   "(.length \"abc\")"                                            [0 "3"]
   "(.indexOf \"abcabc\" \"c\")"                                  [0 "2"]
   "(.startsWith \"abc\" \"ab\")"                                 [0 "true"]
   "(.substring \"abcdef\" 2 4)"                                  [0 "cd"]
   "(Math/sqrt 16)"                                               [0 "4.0"]
   "(Math/abs -5)"                                                [0 "5"]
   "(Integer/parseInt \"42\")"                                    [0 "42"]
   "(try (Integer/parseInt \"x\") (catch NumberFormatException e :nf))" [0 ":nf"]
   "(String/valueOf 5)"                                           [0 "5"]
   "(str (java.util.UUID/fromString \"00000000-0000-0000-0000-000000000001\"))" [0 "00000000-0000-0000-0000-000000000001"]
   "(let [a (java.util.ArrayList.)] (.add a 1) (.add a 2) (.size a))" [0 "2"]
   "(str (doto (StringBuilder.) (.append \"a\") (.append 1)))"    [0 "a1"]
   "(do (printf \"%s-%d\\n\" \"a\" 5) :done)"                    [0 "a-5\n:done"]
   "(do (defprotocol Q (q [this])) (extend-type String Q (q [s] (str s \"!\"))) (q \"a\"))" [0 "a!"]
   "(do (defrecord P [x y]) (map? (->P 1 2)))"                    [0 "true"]
   "(do (defrecord P [x y]) (pr-str (->P 1 2)))"                  [0 "#user.P{:x 1, :y 2}"]
   "(do (defrecord P [x y]) (:z (assoc (->P 1 2) :z 3)))"         [0 "3"]
   "(do (defrecord P [x y]) (pr-str {:k [(assoc (->P 1 2) :z 3)]}))" [0 "{:k [#user.P{:x 1, :y 2, :z 3}]}"]
   "(do (defmethod print-method :my/t [o w] (.write w \"MY\")) (pr-str (with-meta [1] {:type :my/t})))" [0 "MY"]
   "(count (with-out-str (println \"abc\")))"                     [0 "4"]
   "(do (println \"a\") (count (with-out-str (time 1))) (println \"b\") (clojure.pprint/pprint {:a 1}) :c)" [0 "a\nb\n{:a 1}\n:c"]
   "(with-in-str \"a\\nb\" [(read-line) (read-line)])"            [0 "[a b]"]
   "(do (binding [*out* *err*] (println \"aside\")) :said)"       [0 ":said"]
   "(do (defprotocol Q (q [x])) (extend-protocol Q String (q [x] :s) Long (q [x] :l) nil (q [x] :n)) [(q \"a\") (q 1) (q nil)])" [0 "[:s :l :n]"]
   "(do (defprotocol Q (q [x] [x y])) (deftype T [a] Q (q [x] a) (q [x y] [a y])) [(q (T. 1)) (q (T. 1) 2)])" [0 "[1 [1 2]]"]
   "(do (defprotocol Q (q [x])) (q (reify Q (q [_] 7))))"         [0 "7"]
   ;; read "Cannot destructure: (2 0)", or a trap, as the text fell: a block freed under its owner (src/repl/test/session_test.vs
   ;; counts what a line gives back; this is the text it was met in)
   "(do (defprotocol P (f [x])) (deftype T [a] P (f [_] a)) (f (T. 7)))" [0 "7"]
   "(do (defprotocol Q (q [x])) (defrecord R [a] Q (q [r] (:a r))) (q (->R 7)))" [0 "7"]
   "(do (defprotocol Q (q [x])) (try (q 1) (catch IllegalArgumentException e (ex-message e))))"
   [0 "No implementation of method: :q of protocol: #'user/Q found for class: java.lang.Long"]
   ;; a recur to the head of a fn that uses an outer local: compiled, it never ends (docs/semantics.md, 2026-12-25)
   "(defn c3 [k] (fn [n] (if (= n 0) k (recur (dec n))))) (println ((c3 7) 3))" [0 "7"]
   "(let [k 7 m 2] ((fn [a b] (if (= a 0) [k m b] (recur (dec a) (+ b m)))) 3 0))" [0 "[7 2 6]"]
   "(str (reify Object (toString [_] \"me\")))"                  [0 "me"]
   "(do (deftype T [a] Object (toString [_] (str \"T\" a))) (str (T. 5)))" [0 "T5"]
   "(try (throw (ex-info \"m\" {:a 1})) (catch clojure.lang.ExceptionInfo e (:a (ex-data e))))" [0 "1"]
   "(instance? clojure.lang.Keyword :a)"                           [0 "true"]
   "(load-string \"(System/exit 4)\")"                           [4 ""]
   "(try (System/exit 5) (catch Throwable e :threw))"              [5 ""]
   "(do (println \"a\") (System/exit 3))"                         [3 "a"]
   "(do (Thread/sleep 1) :up)"                                    [0 ":up"]
   "(try (do (require '[clojure.string :as s]) (s/trim \" a \")) (catch Throwable e :threw))" [1 ""]})

(deftest an-everyday-line-is-answered-by-the-ready-evaluator
  (when packed?
    (let [d (made "everyday")]
      (doseq [[line [code out]] everyday]
        (testing line
          (let [a (answer d line)]
            (is (= [code out] [(:exit a) (:out a)]) (pr-str a))
            (is (not (str/includes? (:err a) "compiling this line")) (pr-str a)))))
      (is (str/includes? (:err (answer d "(try (nosuch/f 1) (catch Throwable e :threw))")) "No such namespace: nosuch")))))

;; the launcher's rule on every route (vs.c line_print, the released version's text): an answer that is only nil prints nothing, a
;; last line that is only nil is left out, and a nil behind text that ended without a newline stays: `anil`
(deftest a-nil-answer-prints-nothing
  (when packed?
    (let [d (made "nil")]
      (doseq [[line out] {"nil" "" "(when false 1)" "" "(println \"a\")" "a\n" "(do (println \"a\") (println \"b\"))" "a\nb\n"
                          "(print \"a\")" "anil\n" "(do (println \"a\") (print \"b\"))" "a\nbnil\n" "[nil]" "[nil]\n"}]
        (is (= out (:raw (answer d line))) line)))))

(deftest a-name-is-the-working-directory-s
  (when packed?
    (let [d (made "names/work") up (made "names")
          says (fn [line] (let [a (answer d line)] (if (= 0 (:exit a)) (:out a) a)))]
      (fs/write-file (str up "/up.txt") "up")
      (h/proc-run ["ln" "-s" "../up.txt" (str d "/link")] {})
      (is (= "" (says "(spit \"a.txt\" \"rel\")")))
      (is (= "rel" (fs/read-text (str d "/a.txt"))) "written beside the caller")
      (is (= "rel" (says "(slurp \"a.txt\")")))
      (is (= "rel" (says (str "(slurp \"" d "/a.txt\")"))) "an absolute name is the disk's")
      (is (= "up" (says "(slurp \"../up.txt\")")))
      (is (= "up" (says "(slurp \"link\")")) "through a link")
      (is (= "" (says "(spit \"~t\" \"tilde\")")))
      (is (= "tilde" (fs/read-text (str d "/~t"))) "a ~ is a character: the shell's to expand")
      (testing "a working directory that is gone"
        (let [g (made "gone")
              a (h/proc-run ["sh" "-c" (str "cd '" g "' && rmdir '" g "' && '" vs-path "' -e '(try (slurp \"a.txt\") (catch Exception e :none))'")]
                            {:out :capture :err :capture :env {"XDG_CACHE_HOME" (made "cache")}})]
          (is (= ":none" (str/trim (str (:out a)))) (pr-str a)))))))

;; EVERY HOST CALL IS ONE OR THE OTHER. The table vs-load.c binds a program's calls from (WASI_FNS) gives each a kind: 'q', it
;; reads or asks the time, or 'e', its function says VS_EFFECT(). A call added without a kind, or called quiet without a line
;; here, is named by this test: what is not known to be harmless is an effect.
(def harmless
  #{"args_sizes_get" "args_get" "environ_sizes_get" "environ_get"   ;; the run's own arguments and environment
    "random_get" "clock_time_get" "poll_oneoff"                     ;; chance, the time, a wait
    "fd_fdstat_get" "fd_prestat_get" "fd_prestat_dir_name" "fd_filestat_get" "path_filestat_get" "fd_readdir"   ;; what a file is
    "fd_pread" "fd_seek" "fd_close"                                 ;; reading a file at a place, moving in it, letting go of it
    "proc_exit"})                                                   ;; the end itself

(deftest every-host-call-has-a-kind
  (let [c (fs/read-text "src/engine/aot/vs-load.c")
        table (second (re-find #"(?s)static const binding WASI_FNS\[\] = \{\n(.*?)\n\};" c))
        rows (str/split-lines table)]
    (is (> (count rows) 20))
    (doseq [row rows]
      (let [[_ name fn kind] (re-find #"^\s*\{\"(\w+)\", \"[^\"]+\", \(void \*\) (\w+)(?:, '(\w)')?\}" row)
            body (second (re-find (re-pattern (str "(?s)\nstatic [a-z0-9_]+ " fn "\\([^)]*\\) \\{\n(.*?)\n\\}\n")) c))]
        (case kind
          "q" (do (is (contains? harmless name) (str name " is called quiet; is it?"))
                  (is (not (str/includes? (str body) "VS_EFFECT()")) name))
          "e" (is (str/includes? (str body) "VS_EFFECT()") (str name " has an effect and does not say so"))
          (is false (str "a host call of no kind: " row)))))
    (is (str/includes? c "|| (LINE && !WASI_FNS[k].kind) ? 0") "a call of no kind is not bound for a line")))

(deftest z-leaves-nothing (is (do (drop-dir!) (not (fs/directory? @dir)))))
