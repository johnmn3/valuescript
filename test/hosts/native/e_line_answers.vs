;; run: bin/vs compile test/hosts/native/e_line_answers.vs -o <e.wasm>, then
;;      src/engine/aot/out/vs-aot --host --inherit-env --env PWD=<the tree> --dir /::/ <e.wasm>
;; on a tree with an engine pack in it. toolchain/engine-prebuilt/gate-fresh-clone.sh does so on every pack: a pass is the line
;; "<n> passed, 0 failed". `vs test` starts a test without the host's processes, so this file stands outside the suite (2026-12-26).
(ns e-line-answers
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

(def root "the tree" (System/getenv "PWD"))
(def packed? "an engine pack is installed in this tree (a developer's own engine build holds no evaluator to serve from)"
  (fs/directory? (str root "/src/engine/aot/prebuilt/eval-any")))
(deftest a-pack-is-installed (is packed? (str root)))

(def vs-path (str root "/bin/vs"))
(def dir (delay (fs/temp-dir (or (System/getenv "TMPDIR") "/tmp") "vs-e-lines")))
(defn- made [name] (let [d (str @dir "/" name)] (fs/mkdirs d) d))
(defn- drop-dir! [] (fs/rm-rf @dir))
(def cache
  "a cache of this test's own with this machine's C compiler in it, which an install or the first new function makes ready: a line's
   bound is the line's, not clang's"
  (delay (let [d (made "cache") x (System/getenv "XDG_CACHE_HOME")]
           (fs/mkdirs (str d "/vs"))
           (h/proc-run ["ln" "-s" (str (if (str/blank? x) (str (System/getenv "HOME") "/.cache") x) "/vs/cc-wasm") (str d "/vs/cc-wasm")] {})
           d)))

(defn- answer
  "`vs -e line` run in directory `cwd` with a cache of this test's own: {:exit :out :raw :err}, :out trimmed; :exit :late after `bound` seconds"
  ([cwd line] (answer cwd line BOUND-S))
  ([cwd line bound]
   (let [top (made "log") out (str top "/out") err (str top "/err")
         id (h/proc-spawn [vs-path "-e" line]
                          {:session true :cwd cwd :in :null :out :file :out-file out :err :file :err-file err
                           :env {"XDG_CACHE_HOME" @cache "PWD" cwd "VS_E_FORM" nil "VS_E_REST" nil}})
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
   "(let [f 5] (f 1))"                           [1 "" "throw #error {  :cause \"5\"  :via  [{:type java.lang.ClassCastException"]
   "((fn [x] x))"                                [1 "" "throw #error {  :cause \"Wrong number of args (0) passed to a fn\"  :via  [{:type clojure.lang.ArityException"]
   "(nth [1 2] 9)"                               [1 "" "throw #error {  :cause \"nth: index out of bounds: 9\""]
   "(do (println \"start\") (throw \"boom\"))"   [1 "start" "throw boom"]
   "(assert (= 1 2))"                            [1 "" "throw #error {  :cause \"Assert failed: (= 1 2)\"  :via  [{:type java.lang.AssertionError"]
   "(foo 1)"                                     [75 "" "Unable to resolve symbol: foo in this context"]
   "(println \"a\") (require 'no.such.lib)"       [75 "" "X 2 0 0 Could not locate no/such/lib.vs, no/such/lib.clj, no/such/lib.cljc or no/such/lib.cljs on the library roots: no source for namespace no.such.lib (required by e.vs)"]
   "(do (println 1) (foo 1))"                    [75 "" "Unable to resolve symbol: foo in this context"]
   "(let [a])"                                   [75 "" "vs-analyze: unsupported form let"]
   ;; the place the reader stopped at: line and byte
   "(+ 1"                                        [75 "" "EOF while reading, expected ) (line 2, col 1)\n"]
   "(+ 1\n"                                      [75 "" "EOF while reading, expected ) (line 3, col 1)\n"]
   "(+ 1))"                                      [75 "" "Unmatched delimiter: ) (line 1, col 6)\n"]
   "(println \"a\")) (+ 1 2)"                    [75 "" "Unmatched delimiter: ) (line 1, col 14)\n"]
   "(+ 1\n 2]\n  )"                              [75 "" "Unmatched delimiter: ] (line 2, col 3)\n"]
   ;; the same without a try as with one: a compiled program has no evaluator, so nobody else has the answer
   "(eval '(pmap inc [1 2]))"                    [1 "" "Unable to resolve symbol: "]
   "(do (println \"a\") (eval '(fold + [1 2])))" [1 "a" "Unable to resolve symbol: fold in this context"]})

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

(def lacking "what the prepared evaluator meets only in the middle of the run: a library it does not carry, by a name made there"
  "(let [n 'clojure.test.check] (require n))")
(def once
  "a line that writes one x and then stops -> its exit"
  {"(do (spit \"n\" \"x\" :append true) (throw (ex-info \"x\" {})))" 1
   (str "(do (spit \"n\" \"x\" :append true) " lacking ")") 70
   (str "(do (def d (delay (spit \"n\" \"x\" :append true))) @d " lacking ")") 70
   (str "(do (let [a (agent 0)] (send a (fn [_] (spit \"n\" \"x\" :append true))) (await a)) " lacking ")") 70
   (str "(map (fn [_] (spit \"n\" \"x\" :append true) " lacking ") [1])") 70     ;; as the answer is printed
   ;; behind an evaluation of the line's own nothing is handed on, so nothing is a fault either: it throws (vs.repl.eval asked)
   "(do (spit \"n\" \"x\" :append true) (load-string \"(deref (future 1))\"))" 1})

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
              (is (and (str/includes? (:err a) "clojure.test.check") (str/includes? (:err a) "vs run")) "names what is missing and the way on")))
          (recur (next xs) (inc i)))))))

(deftest a-line-the-evaluator-cannot-run-says-the-wait
  (when packed?
    ;; the second: a library the tree has, that this evaluator does not carry
    (doseq [line ["(deref (future 41))" "(try (do (require 'clojure.test.check) :there) (catch Throwable e :missing))"]]
      (let [a (answer (made "wait") line 10)]
        (is (str/includes? (:err a) "vs: compiling this line, which can take minutes: the ready evaluator has not got") (pr-str a))))
    ;; more arguments than these take there. MEASURED before (2026-12-26): each ended in "Wrong number of args (7) passed to a fn"
    ;; (five in a line: the launcher keeps some 400 bytes of the reason)
    (doseq [calls (partition-all 5
                [["agent" 7] ["aget" 7] ["aset" 8] ["atom" 7] ["await" 6] ["await-for" 7] ["extend" 7] ["make-array" 7]
                 ["ref" 7] ["send" 7] ["send-off" 7] ["send-via" 7] ["sequence" 7] ["sorted-map-by" 7] ["sorted-set-by" 7]])]
      (let [a (answer (made "wait") (str "(do " (str/join " " (map (fn [[nm k]] (str "(" nm (apply str (repeat k " 1")) ")")) calls)) ")") 6)]
        (doseq [[nm k] calls] (is (str/includes? (:err a) (str nm " of " k " arguments")) (pr-str a)))))
    ;; and nothing of the line has run by then, whatever stands in front of the call
    (doseq [[i front] (map-indexed vector ["(println \"a\")" "(spit \"n\" \"x\" :append true)" "(def q (do (println \"a\") (atom 0)))"
                                           "(def q (atom 0)) (println (swap! q inc))"])]
      (let [d (made (str "front" i)) a (answer d (str front " (sorted-set-by > 1 2 3 4 5 6)") 6)]
        (testing front
          (is (str/includes? (:err a) "the ready evaluator has not got sorted-set-by of 7 arguments") (pr-str a))
          (is (= "" (:out a)) (pr-str a))
          (is (not (fs/file? (str d "/n")))))))))

(deftest a-tagged-value-is-printed
  (when packed?
    (let [d (made "tag")]
      (is (= "#inst \"2020-01-01T00:00:00.000-00:00\"" (:out (answer d "#inst \"2020-01-01\""))))
      (is (= "#uuid \"00000000-0000-0000-0000-000000000000\"" (:out (answer d "(pr-str #uuid \"00000000-0000-0000-0000-000000000000\")")))))))

(def everyday
  "line -> [exit, what it prints]; a line's last value is shown by scripts/eval-render.vs, on the compiled route too: a string
   without quotes. The values are Clojure 1.12.0's, asked line by line (2026-12-25). MEASURED before (2026-12-25), the evaluator built from the released pair: the host classes'
   lines went to a compile of minutes; a record that is printed ended the run with exit 134, and `(map? r)` answered false; the
   alias in a try answered :threw; `(binding [*out* *err*] …)` was refused"
  {"(.toUpperCase \"abc\")"                                       [0 "ABC"]
   "(.length \"abc\")"                                            [0 "3"]
   "(.indexOf \"abcabc\" \"c\")"                                  [0 "2"]
   ;; a compile of minutes until 2026-12-26: the evaluator had no name for what dosync is made of
   "(let [r (ref 1)] (dosync (alter r inc) (commute r inc)) @r)"  [0 "3"]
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
   ;; a library nobody has: the compiler finds no file by its own roots, so the require throws at once, Clojure's class and words
   ;; (2026-12-25: this was handed to the compiler, and `:threw` took minutes; the release before answered it by its own lack)
   "(try (require 'no.such.lib) (catch Throwable e :threw))"      [0 ":threw"]
   "(try (use 'no.such.lib) (catch Throwable e :threw))"          [0 ":threw"]
   "(let [n 'no.such.lib] (try (require n) :there (catch Exception e :missing)))" [0 ":missing"]
   "(defn f [] (require '[no-such.lib :as n])) (try (f) (catch java.io.FileNotFoundException e (.getMessage e)))"
   [0 "Could not locate no_such/lib__init.class, no_such/lib.clj or no_such/lib.cljc on classpath."]
   ;; read "Cannot destructure: (2 0)", or a trap, as the text fell: a block freed under its owner (src/repl/test/session_test.vs
   ;; counts what a line gives back; this is the text it was met in)
   "(do (defprotocol P (f [x])) (deftype T [a] P (f [_] a)) (f (T. 7)))" [0 "7"]
   "(do (defprotocol Q (q [x])) (defrecord R [a] Q (q [r] (:a r))) (q (->R 7)))" [0 "7"]
   "(do (defprotocol Q (q [x])) (try (q 1) (catch IllegalArgumentException e (ex-message e))))"
   [0 "No implementation of method: :q of protocol: #'user/Q found for class: java.lang.Long"]
   ;; a recur to the head of a fn that uses an outer local: compiled, it never ends (docs/semantics.md, 2026-12-25).
   ;; Its row is green on a pair with kernel commit 19984f832cf, and red (:late, stopped after BOUND-S) on one before it
   "(defn c3 [k] (fn [n] (if (= n 0) k (recur (dec n))))) (println ((c3 7) 3))" [0 "7"]
   "(let [k 7 m 2] ((fn [a b] (if (= a 0) [k m b] (recur (dec a) (+ b m)))) 3 0))" [0 "[7 2 6]"]
   "(str (reify Object (toString [_] \"me\")))"                  [0 "me"]
   "(do (deftype T [a] Object (toString [_] (str \"T\" a))) (str (T. 5)))" [0 "T5"]
   "(try (throw (ex-info \"m\" {:a 1})) (catch clojure.lang.ExceptionInfo e (:a (ex-data e))))" [0 "1"]
   "(instance? clojure.lang.Keyword :a)"                           [0 "true"]
   "(load-string \"(System/exit 4)\")"                           [4 ""]
   "(load-string \"(println 1) (System/exit 4) (println 2)\")"    [4 "1"]
   "(try (System/exit 5) (catch Throwable e :threw))"              [5 ""]
   ;; what is missing in a text the line itself evaluates is an exception of the line's, at once (vs.repl.eval asked)
   "(try (eval '(fold + [1 2])) (catch Throwable e (ex-message e)))" [0 "Unable to resolve symbol: fold in this context"]
   "(try (load-string \"(java.time.LocalDate/of 2020 1 2)\") (catch Throwable e :threw))" [0 ":threw"]
   "(try (eval '(nosuch/f 1)) (catch Throwable e (ex-message e)))"  [0 "No such namespace: nosuch"]
   "(eval '(try (pmap inc [1 2]) (catch Throwable e :inner)))"     [0 ":inner"]
   "(try ((eval '(fn [x] (pmap inc [x]))) 4) (catch Throwable e :threw))" [0 ":threw"]
   "(try (load-string \"(require 'clojure.test.check)\") (catch Throwable e :threw))" [0 ":threw"]
   "(do (println \"a\") (System/exit 3))"                         [3 "a"]
   ;; the word alone: until 2026-12-26 any line with "exit" in it, in a string too, went to the compiler
   "(println \"exit\")"                                          [0 "exit"]
   "(let [exit 4] exit)"                                          [0 "4"]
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

;; A VAR IN HAND, AND NAMES MADE WHILE THE LINE RUNS. MEASURED before (2026-12-26), where the release before had compiled the line: a
;; core var without a value (`((resolve 'inc) 1)` a NullPointerException), a line's own var a Symbol (`(class #'y)`; `(map #'x [1])`
;; answered (nil), in the release before as well), `(ns-publics 'user)` empty, a name defined by a macro or by load-string refused
;; before the line ran, `(.write *out* …)` on the stream of the whole run, a core var's doc, arglists and :macro nothing at all
(def vars "line -> what it prints: Clojure 1.12.0's answer and the compiled program's"
  {"((resolve 'inc) 1)"                                                        "2"
   "((deref (resolve 'map)) inc [1])"                                          "(2)"
   "(map (resolve 'str) [1])"                                                  "(1)"
   "((find-var 'clojure.core/inc) 1)"                                          "2"
   "((intern 'user 'zq (fn [a] a)) 1)"                                         "1"
   "(defn x [a] a) [(map #'x [1]) (apply #'x [2]) ((comp #'x inc) 3)]"         "[(1) 2 4]"
   "(defn x [a] a) ((get (ns-interns 'user) 'x) 4)"                            "4"
   "(defn x [a] a) (contains? (ns-publics 'user) 'x)"                          "true"
   "(def y 1) [(class #'y) (.isBound #'y) (.deref #'y)]"                       "[class clojure.lang.Var true 1]"
   "(def y 1) (do (add-watch #'y :k (fn [_ _ a b] (println a b))) (alter-var-root #'y inc))" "1 2\n2"
   "(def y 1) (def s (atom [])) (add-watch #'y :k (fn [_ _ a b] (swap! s conj [a b]))) (alter-var-root #'y inc) (def y 7) @s" "[[1 2] [2 7]]"
   "(def ^:dynamic y 1) (binding [y 2] (set! y 3) [y @#'y (var-get #'y)])"     "[3 3 3]"
   "[1 2 #'inc]"                                                               "[1 2 #'clojure.core/inc]"
   "((resolve 'vector) 1 2 3 4 5 6 7 8 9)"                                     "[1 2 3 4 5 6 7 8 9]"
   "[(apply (resolve '+) (range 10)) (reduce (resolve '+) [1 2 3])]"           "[45 6]"
   ;; from the seventh argument on a function of the vocabulary goes round itself (vs.repl.eval own-fns): out of memory without its entry
   "(apply (resolve '*) (range 1 10))"                                         "362880"
   ;; a number function in hand is the one its bare name reads as: 6, (0.5 1 1.5), 1/4 and a refusal of nine arguments without that
   "(reduce #'+ [1/2 1/3])"                                                    "5/6"
   "(map #'/ [1 2 3] [2 2 2])"                                                 "(1/2 1 3/2)"
   "(apply #'max [1/2 1/3 1/4])"                                               "1/2"
   "(apply (resolve '/) [1 2 3])"                                              "1/6"
   "(apply #'*' (range 1 10))"                                                 "362880"
   "(apply @#'+ [1/2 0.25])"                                                   "0.75"
   "(apply (ns-resolve 'clojure.core '-) [10N 3N])"                            "7"
   "[(map #'byte [97 200]) ((resolve 'byte) 97)]"                              "[(97 -56) 97]"
   ;; the library code in the evaluator reads `byte` through the same var: a ClassCastException, "97", before (2026-12-26)
   "[(String. (.getBytes \"a\u20ac\" \"UTF-8\") \"UTF-8\") (String. (byte-array [0 97 0 98]) \"UTF-16BE\")]" "[a\u20ac ab]"
   "(vec (.getBytes \"a\u00e9\" \"UTF-32\"))"                                   "[0 0 0 97 0 0 0 -23]"
   ;; and `count` and `subs` in hand count characters, as by name: 3 and "ello" before
   "[(map #'count [\"\u00e9a\"]) (try ((resolve 'subs) \"hello\" 1 9) (catch Throwable e :threw))]" "[(2) :threw]"
   ;; five and six arguments behind a comparator are answered here, one more is the compiler's
   "[(sorted-set-by > 1 2 3 4 5) (str (sorted-map-by > 1 :a 2 :b))]"           "[#{5 4 3 2 1} {2 :b, 1 :a}]"
   ;; six sets and more
   "(do (require 'clojure.set) (count (clojure.set/union #{1} #{2} #{3} #{4} #{5} #{6})))"                   "6"
   "(do (require 'clojure.set) (apply clojure.set/difference #{1 9} (map hash-set (range 7))))"              "#{9}"
   "(do (require 'clojure.set) (apply clojure.set/intersection (map (fn [i] #{0 (inc i)}) (range 8))))"      "#{0}"
   "[(:ns (meta #'when)) (:name (meta #'*out*)) (:ns (meta #'*out*))]"         "[clojure.core *out* clojure.core]"
   "(def ^:dynamic y 1) [(alter-var-root #'y inc) y (binding [y 9] (alter-var-root #'y inc) y) y]" "[2 2 9 3]"
   "(def y 1) [(with-redefs [y 2] [y @#'y]) y]"                                "[[2 2] 1]"
   "(:arglists (meta (defn y [a b] 1)))"                                       "([a b])"
   "(subs (:doc (meta #'map)) 0 9)"                                            "Returns a"
   "[(:macro (meta #'when)) (:arglists (meta #'when))]"                        "[true ([test & body])]"
   "(defmacro m \"d\" [x] x) [(:macro (meta #'m)) (:doc (meta #'m))]"          "[true d]"
   "(class *ns*)"                                                              "class clojure.lang.Namespace"
   "(let [w (java.io.StringWriter.)] (binding [*out* w] (.write *out* \"abc\")) (str w))" "abc"
   "(defmacro mk [n] `(def ~n 5)) (mk zz) zz"                                  "5"
   "(do (load-string \"(def zz 1)\") (load-string \"zz\"))"                    "1"
   "(load-string \"(defn f [] 5)\") (f)"                                       "5"})

(deftest a-var-is-the-program-s-own-and-a-name-may-be-made-as-the-line-runs
  (when packed?
    (let [d (made "vars")]
      (doseq [[line out] vars]
        (testing line
          (let [a (answer d line)]
            (is (= [0 out] [(:exit a) (:out a)]) (pr-str a))
            (is (not (str/includes? (:err a) "compiling this line")) (pr-str a))))))))

;; A LINE THAT GIVES A CORE FUNCTION'S NAME A MEANING OF ITS OWN, FOR GOOD OR FOR A WHILE, AND A NAME IT ONLY DECLARES. The evaluator's own
;; code calls `assoc`, `inc` and the rest too. MEASURED while its core vars were repaired (2026-12-26): of 865 names six ended the line
;; in a ClassCastException of the evaluator's own, (def assoc 1) (def b 2) [assoc b] one of them; a declared name called answered nil
(def taken "line -> what it prints: the released version's answer and the compiled program's"
  {"(def assoc 1) (def b 2) [assoc b]"                                         "[1 2]"
   "(defn inc [x] :mine) (inc 1)"                                              ":mine"
   "(def conj 1) (def dec 2) (def dissoc 3) (def print-str 4) (def swap! 5) [conj dec dissoc print-str swap!]" "[1 2 3 4 5]"
   "(defn count [x] :c) [(count [1]) (map count [[1]])]"                       "[:c (:c)]"
   "(with-redefs [inc dec] (map inc [1]))"                                     "(2)"
   "(def y 1) (do (with-redefs [assoc (fn [& _] :red)] (def y 2)) y)"          "2"
   "(declare f) (defn g [] (f 1)) (defn f [x] (* 2 x)) [(g) (f 4) (map f [1])]" "[2 8 (2)]"
   "(declare f) (try (f 1) (catch Throwable e (ex-message e)))"                "Attempting to call unbound fn: #'user/f"
   "(declare f) (try (doall (map f [1])) (catch IllegalStateException e :unbound))" ":unbound"
   "(declare d) (defonce d 5) d"                                               "5"})

(deftest a-core-name-may-be-the-line-s-own
  (when packed?
    (let [d (made "taken")]
      (doseq [[line out] taken]
        (testing line
          (let [a (answer d line)]
            (is (= [0 out] [(:exit a) (:out a)]) (pr-str a))
            (is (not (str/includes? (:err a) "compiling this line")) (pr-str a)))))
      (is (= 1 (:exit (answer d "(declare f) (f 1)"))) "uncaught, it ends the line"))))

;; A TYPE, A RECORD OR A REIFIED OBJECT THAT IS ONE OF CLOJURE'S OR JAVA'S OWN INTERFACES. MEASURED before (2026-12-26): of 36 such
;; lines the evaluator missed the first two, which the release before had compiled: the type said ClassCastException, the record
;; printed nothing at all, exit 0
(def interfaces "line -> what it prints, Clojure 1.12.0's answer; the compiled program's too, but for `invoke` with none or three arguments"
  {"('a {'a 1})"
   "1"
   "('b {'a 1} 7)"
   "7"
   "(deftype T [a] clojure.lang.IFn (invoke [_ x] (+ a x))) ((T. 4) 1)"
   "5"
   "(defrecord R [a] clojure.lang.IFn (invoke [_ x] (+ a x))) ((->R 4) 1)"
   "5"
   "(defrecord R [a] clojure.lang.IFn (invoke [_ x] (+ a x))) [((->R 4) 1) (map (->R 4) [1 2]) (apply (->R 4) [3]) (:a (->R 4))]"
   "[5 (5 6) 7 4]"
   "(deftype T [a] clojure.lang.IFn (invoke [_] :none) (invoke [_ x] [:one x]) (invoke [_ x y] [:two x y]) (invoke [_ x y z] [:three x y z])) [((T. 4)) ((T. 4) 1) ((T. 4) 1 2) ((T. 4) 1 2 3)]"
   "[:none [:one 1] [:two 1 2] [:three 1 2 3]]"
   "(deftype T [a] clojure.lang.IFn (invoke [_ x] (+ a x))) (let [t (T. 1)] (loop [i 0] (if (< i 3) (recur (t i)) i)))"
   "3"
   "(deftype T [a] clojure.lang.IFn (invoke [_ x] (+ a x))) (map (T. 4) [1 2])"
   "(5 6)"
   "(deftype T [a] clojure.lang.IFn (invoke [_ x] (+ a x)) (applyTo [_ s] (apply + a s))) (apply (T. 4) [1])"
   "5"
   "(deftype T [a] clojure.lang.IFn (invoke [_ x] (+ a x))) (ifn? (T. 4))"
   "true"
   "(deftype T [a] clojure.lang.IDeref (deref [_] a)) @(T. 4)"
   "4"
   "(deftype T [a] clojure.lang.ILookup (valAt [_ k] [a k]) (valAt [_ k d] [a k d])) (get (T. 4) :x)"
   "[4 :x]"
   "(deftype T [a] clojure.lang.ILookup (valAt [_ k] [a k]) (valAt [_ k d] [a k d])) (:x (T. 4))"
   "[4 :x]"
   "(deftype T [a] clojure.lang.Counted (count [_] a)) (count (T. 4))"
   "4"
   "(deftype T [a] clojure.lang.Seqable (seq [_] (seq [a a]))) (seq (T. 4))"
   "(4 4)"
   "(deftype T [a] clojure.lang.Seqable (seq [_] (seq [a a]))) (map inc (T. 4))"
   "(5 5)"
   "(deftype T [a] clojure.lang.Indexed (nth [_ i] (+ a i)) (nth [_ i d] (+ a i))) (nth (T. 4) 2)"
   "6"
   "(deftype T [a] Object (toString [_] (str \"T\" a))) (str (T. 4))"
   "T4"
   "(deftype T [a] Object (equals [_ o] true)) (= (T. 4) 1)"
   "true"
   "(deftype T [a] Object (hashCode [_] a)) (.hashCode (T. 4))"
   "4"
   "(deftype T [a] Comparable (compareTo [_ o] (compare a (.-a o)))) (compare (T. 4) (T. 5))"
   "-1"
   "(.run (reify Runnable (run [_] (println 5))))"
   "5"
   "(.call (reify java.util.concurrent.Callable (call [_] 5)))"
   "5"
   "(deftype T [a] clojure.lang.IPersistentCollection (cons [_ x] [a x]) (count [_] 1) (empty [_] nil) (equiv [_ o] false) (seq [_] nil)) (conj (T. 4) 5)"
   "[4 5]"
   "(deftype T [a] clojure.lang.IObj (meta [_] {:m a}) (withMeta [_ m] (T. m))) (meta (T. 4))"
   "{:m 4}"
   "(deftype T [a] clojure.lang.IObj (meta [_] {:m a}) (withMeta [_ m] (T. m))) (.-a (with-meta (T. 4) {:z 1}))"
   "{:z 1}"
   "(deftype T [a] clojure.lang.Named (getName [_] \"n\") (getNamespace [_] \"ns\")) (name (T. 4))"
   "n"
   "(deftype T [a] clojure.lang.Associative (assoc [_ k v] [a k v]) (containsKey [_ k] true) (entryAt [_ k] nil)) (assoc (T. 4) :k 1)"
   "[4 :k 1]"
   "(deftype T [a] clojure.lang.IAtom (swap [_ f] (f a)) (reset [_ v] v)) (swap! (T. 4) inc)"
   "5"
   "(deftype T [a] java.io.Closeable (close [_] (println \"closed\"))) (with-open [t (T. 4)] (.-a t))"
   "closed\n4"
   "(deftype T [a] clojure.lang.IPending (isRealized [_] true)) (realized? (T. 4))"
   "true"
   "(deftype T [a] clojure.lang.Sequential) (sequential? (T. 4))"
   "true"
   "(deftype T [a] clojure.lang.IHashEq (hasheq [_] 42)) (hash (T. 4))"
   "42"
   "(deftype T [a] clojure.lang.Reversible (rseq [_] (list a))) (rseq (T. 4))"
   "(4)"})

;; docs/semantics.md, "A reified interface, and three a type may implement": compiled programs answer the same
;; what has no `invoke` is refused in Clojure's words; a compiled program without vs.interop answered nil
(def not-functions "line -> a part of its error"
  {"(defrecord R [a]) ((->R 4) :a)"  "class user.R cannot be cast to class clojure.lang.IFn"
   "(deftype T [a]) ((T. 4) 1)"      "class user.T cannot be cast to class clojure.lang.IFn"
   "(deftype T [a] clojure.lang.IFn (invoke [_ x] x)) ((T. 4) 1 2)" "clojure.lang.ArityException"})

(def interfaces-wrong "line -> [exit, what it prints, a part of its error, what Clojure 1.12.0 answers]: open faults"
  {"((reify clojure.lang.IFn (invoke [_ x] (+ 4 x))) 1)"
   [0 "" "" "5"]
   "@(reify clojure.lang.IDeref (deref [_] 7))"
   [1 "" "deref: not an atom or volatile" "7"]
   "(deftype T [a] Comparable (compareTo [_ o] (compare a (.-a o)))) (map (fn [x] (.-a x)) (sort [(T. 5) (T. 4)]))"
   [1 "" "Cannot compare" "(4 5)"]
   "(sort (reify java.util.Comparator (compare [_ a b] (- b a))) [1 3 2])"
   [0 "(2 3 1)" "" "(3 2 1)"]
   "(deftype T [a] clojure.lang.IReduceInit (reduce [_ f i] (f i a))) (reduce + 1 (T. 4))"
   [1 "" "Don't know how to create ISeq from: object" "5"]
   "(deftype T [a] Iterable (iterator [_] (.iterator [a]))) (seq (T. 4))"
   [1 "" "Don't know how to create ISeq from: user.T" "(4)"]})

(deftest a-type-answers-by-the-interface-it-implements
  (when packed?
    (let [d (made "iface")]
      (doseq [[line out] interfaces]
        (testing line
          (let [a (answer d line)] (is (= [0 out ""] [(:exit a) (:out a) (:err a)])))))
      (doseq [[line text] not-functions]
        (testing line
          (let [a (answer d line)]
            (is (= [1 ""] [(:exit a) (:out a)]) (pr-str a))
            (is (str/includes? (:err a) text) (pr-str a)))))
      (doseq [[line [code out text clojure]] interfaces-wrong]
        (testing (str "an open fault, Clojure answers " clojure ": " line)
          (let [a (answer d line)]
            (is (= [code out] [(:exit a) (:out a)]) (pr-str a))
            (is (str/includes? (:err a) text) (pr-str a))))))))

;; MEASURED before (2026-12-26): a line that ended inside a library's load (an exit there, or something this evaluator has not got)
;; went on, and a catch round the require took its end for the library's error: the first two answered, then ended with exit 70
(deftest a-library-of-the-project-s-own
  (when packed?
    (let [d (made "project")]
      (fs/mkdirs (str d "/src"))
      (fs/write-file (str d "/deps.edn") "{:paths [\"src\"]}")
      (fs/write-file (str d "/src/needs.vs") "(ns needs (:require [no.such.lib])) (def x 1)")
      (fs/write-file (str d "/src/exits.vs") "(ns exits) (println \"in\") (System/exit 3) (println \"never\")")
      (fs/write-file (str d "/src/plain.vs") "(ns plain) (defn f [x] (* 2 x))")
      (doseq [[line answer-is] {"(require '[plain :as p]) (p/f 21)"                                   [0 "42" ""]
                                "(try (require 'needs) (catch Throwable e :threw))"                   [0 ":threw" ""]
                                "(do (println 1) (try (require 'needs) (catch Throwable e :threw)))"  [0 "1\n:threw" ""]
                                "(let [n 'needs] (try (require n) (catch Throwable e :threw)))"       [0 ":threw" ""]
                                "(require 'exits)"                                                    [3 "in" ""]
                                "(try (require 'exits) (catch Throwable e :threw))"                   [3 "in" ""]}]
        (testing line
          (let [a (answer d line)] (is (= answer-is [(:exit a) (:out a) (:err a)]))))))))

;; A DEFINITION IN FRONT CHANGES NOTHING OF WHAT THE REST PRINTS (2026-12-26). A line with a new function is a program of its own
;; (vs-unit.c), one without is the ready evaluator's: a line for each kind of value, of ending and of stream, asked both ways.
;; MEASURED before: a string, "a" and :k in a map had their quotes, a class lost its word, "" printed a line, and a uuid ended the
;; run with "call stack exhausted". An object's address and a form's place in the program are the run's own.
;; Not in the table: `(declare a)`, `(defmulti a :k)` and `(defprotocol P (a [x]))` as the last form. After a definition they print
;; the var, as Clojure does for the first two; alone they print nothing, as in the release before.
(def kinds
  ["nil" "true" "false" "\"\"" "\"a \\\"q\\\" b\\nc\"" "\\a" "\\newline" "[\\a \"s\" nil]" ":k" ":n/k" "'sym" "'n/sym" "1N" "1.50M" "1/2" "2.0" "1e20" "0.1" "##NaN" "##Inf" "[##NaN -0.0 1e-7]"
   "String" "(class 1)" "(do (defrecord R [a]) (->R 1))" "(do (deftype T [a]) (T. 1))" "(do (deftype Q [a] Object (toString [_] \"qq\")) (Q. 1))" "(reify Object (toString [_] \"me\"))"
   "inc" "(fn [x] x)" "#'inc" "(do (def q 5) #'q)" "(def q 5)" "(defn q [] 5)" "(def x)" "(uuid \"00000000-0000-0000-0000-000000000000\")" "(map #'uuid [\"00000000-0000-0000-0000-000000000000\"])"
   "(atom 1)" "(volatile! 1)" "(delay 1)" "(promise)" "(agent 1)" "(ref 1)" "(reduced 1)" "*ns*" "(find-ns 'user)"
   "(ex-info \"m\" {:a 1})" "(try (/ 1 0) (catch Exception e e))" "(throw (ex-info \"m\" {:a 1}))" "(throw (Exception. \"z\"))" "(/ 1 0)" "(nth [1 2] 9)" "(assert (= 1 2))"
   "(map inc [1 2 3])" "(range 200)" "(lazy-seq nil)" "()" "#{1}" "{:a \"b\" :c \\d}" "(first {:a 1})" "(with-meta [1] {:m 1})" "(transient [])" "(sorted-map 3 4 1 2)"
   "(java.util.Date. 0)" "#inst \"2020-01-01\"" "[#inst \"2020-01-01\"]" "#uuid \"00000000-0000-0000-0000-000000000000\"" "[#uuid \"00000000-0000-0000-0000-000000000000\"]"
   "(byte-array [1 2])" "(int-array 2)" "(object-array 1)" "(char-array \"ab\")" "(re-pattern \"a.b\")" "#\"re\"" "[1] #\"re\"" "#\"a b(c\" 2" "#:a{:b 1}" "(StringBuilder. \"x\")"
   "(String. (byte-array [97 98]))" "(String. (.getBytes \"hé\" \"UTF-16LE\") \"UTF-16LE\")" "(slurp (.getBytes \"abc\"))" "(java.util.ArrayList. [1 2])" "(java.util.HashMap. {:a 1})"
   "(do (set! *print-length* 2) (range 9))" "(binding [*print-length* 2] (range 9))" "(binding [*print-length* 2] (println (range 9)))" "(do (set! *print-level* 1) [[1 [2]]])"
   "(println \"x\")" "(print \"x\")" "(prn \"x\")" "(println \"\")" "(println \"nil\")" "\"nil\"" "(do (print \"x\") 5)" "(do (println \"x\") \"y\")" "(do (print \"x\\n\\n\") \"y\\n\\n\")" "(with-out-str (println 1))"
   "(binding [*out* *err*] (println \"e\") 3)" "(do (println \"a\") (/ 1 0))" "(System/exit 3)" "(do (println \"a\") (System/exit 0))" "(println 1) (println 2)" "1 2 3"
   "(ns foo.bar) *ns*" "(in-ns 'x) *ns*" "(require '[clojure.string :as s]) (s/upper-case \"a\")" "(eval '(+ 1 2))" "(pr-str \"a\\\"b\")" "(comment 1)" "\"é 漢 😀\""])

(deftest a-definition-in-front-changes-nothing
  (when packed?
    (let [d (made "kinds")
          said (fn [line]
                 (let [a (answer d line)]
                   [(:exit a) (:raw a) (str/replace (str/replace (:err a) #"^vs: preparing[^\n]*\n" "") #"RUN-TRIP form \d+" "RUN-TRIP")]))
          own (fn [r] (mapv (fn [s] (if (string? s) (str/replace s #"0x[0-9a-f]+|@[0-9a-f]{5,}" "#") s)) r))]
      (doseq [line kinds]
        (is (= (own (said line)) (own (said (str "(defn zz [] 1) " line)))) line)))))

;; EVERY KIND OF VALUE GIVEN TO A DEFINITION OF THE LINE AND TAKEN BACK FROM IT. The definition is compiled, the rest is the evaluator's,
;; and a value one of them made is used by the other. The answers are Clojure 1.12.0's, printed as a line prints. MEASURED before
;; (2026-12-26): a String made of bytes behind a definition threw a ClassCastException, "97" (vs-unit.c BYTE), and a pattern standing
;; by itself there was cut in two by the launcher and compiled for minutes (vs.c e_form_end; the rows of `kinds` above)
(def across "line -> what it prints"
  {"(defn f [b] (String. b)) (f (byte-array [97 98]))" "ab"
   "(defn f [s] (.getBytes s \"UTF-8\")) (String. (f \"hé\") \"UTF-8\")" "hé"
   "(defn f [] (java.io.ByteArrayInputStream. (byte-array [97 98]))) (slurp (f))" "ab"
   "(defn f [a] (vec a)) [(f (int-array [1 2])) (f (double-array [1.5])) (f (char-array \"ab\")) (f (to-array [1 :a nil])) (f (boolean-array 1)) (f (byte-array [-1]))]" "[[1 2] [1.5] [a b] [1 :a nil] [false] [-1]]"
   "(defn f [n] (int-array n)) (let [a (f [1 2])] (aset a 0 (int 9)) [(vec a) (reduce + a) (alength a)])" "[[9 2] 11 2]"
   "(defn f [l m] (.add l 3) [(.size l) (vec l) (.get m :a)]) (f (java.util.ArrayList.) (doto (java.util.HashMap.) (.put :a 1)))" "[1 [3] 1]"
   "(defn f [] (doto (java.util.ArrayList.) (.add \"p\") (.add nil))) [(.get (f) 0) (.get (f) 1) (.size (f))]" "[p nil 2]"
   "(defn f [b] (.append b \"y\") b) (str (f (StringBuilder. \"x\")))" "xy"
   "(defn f [r] (slurp r)) (f (java.io.StringReader. \"ab\"))" "ab"
   "(defn f [r] (assoc r :b 2)) (defrecord R [a]) (pr-str (f (->R 1)))" "#user.R{:a 1, :b 2}"
   "(defn f [x y] (= x y)) (defrecord R [a]) [(f (->R 1) (->R 1)) (f (->R 1) {:a 1})]" "[true false]"
   "(defn f [x] (.-a x)) (deftype T [a]) (f (T. 1))" "1"
   "(defn f [g] (map g [1 2])) [(f inc) (f (fn [x] (* 3 x))) (f {1 :a}) (f #{2}) (f (partial + 1)) (f (comp str inc))]" "[(2 3) (3 6) (:a nil) (nil 2) (2 3) (2 3)]"
   "(defn f [n] (fn [& r] (apply + n r))) [((f 1) 2 3) (map (f 1) [1 2]) (apply (f 0) (range 40))]" "[6 (2 3) 780]"
   "(defn f [x] (mapv str [(* x 2) (class x)])) (map f [1N 1.50M 1/2 2.5 12345678901234567890N])" "([2 class clojure.lang.BigInt] [3.00 class java.math.BigDecimal] [1 class clojure.lang.Ratio] [5.0 class java.lang.Double] [24691357802469135780 class clojure.lang.BigInt])"
   "(defn f [x] [(str (+' x 1)) (- x)]) (f 9223372036854775807)" "[9223372036854775808 -9223372036854775807]"
   "(defn f [x] [x (nil? x) (= x \\a) (str x)]) (map f [\\a nil \"a\" \\é])" "([a false true a] [nil true false ] [a false false a] [é false false é])"
   "(defn f [a b c d] [(swap! a inc) @a @b (vswap! c inc) (dosync (alter d inc))]) (f (atom 1) (delay 5) (volatile! 1) (ref 1))" "[2 2 5 2 2]"
   "(defn f [g] (try (g) (catch ArithmeticException e (ex-message e)))) (f (fn [] (/ 1 0)))" "Divide by zero"
   "(defn f [] (throw (ex-info \"m\" {:a 1}))) (try (f) (catch Exception e [(ex-message e) (ex-data e)]))" "[m {:a 1}]"
   "(defn f [m] [(first m) (meta m) (get m nil)]) (f (with-meta (sorted-map 2 :b 1 :a) {:m 1}))" "[[1 :a] {:m 1} nil]"
   "(defn f [x] (lazy-seq (cons x (f (inc x))))) (take 3 (f 1))" "(1 2 3)"
   "(defn f [m s] [(re-find m) (re-find s \"abb\")]) (f (re-matcher #\"b\" \"abb\") #\"b+\")" "[b bb]"
   "(defn f [d u] [(.getTime d) (str u) (inst? d) (uuid? u)]) (f #inst \"2020-01-01\" #uuid \"00000000-0000-0000-0000-000000000001\")" "[1577836800000 00000000-0000-0000-0000-000000000001 true true]"
   "(defn f [g] (g)) (let [w (java.io.StringWriter.)] (f (fn [] (.write w \"q\"))) (str w))" "q"
   "(defn f [q] (.pop q) (.push q 3) q) (vec (f (doto (java.util.ArrayDeque.) (.push 1) (.push 2))))" "[3 1]"
   "(defn f [t] (conj! t 1)) (persistent! (f (transient [])))" "[1]"
   "(defn f [p x] (p x)) (defprotocol P (p [x])) (extend-type Long P (p [x] (inc x))) (f p 1)" "2"
   "(defn f [m x] (m x)) (defmulti m :k) (defmethod m 1 [_] :one) (defmethod m :default [_] :other) [(f m {:k 1}) (f m {:k 2})]" "[:one :other]"
   "(def ^:dynamic *d* 1) (defn f [] *d*) [(f) (binding [*d* 2] (f))]" "[1 2]"
   "(defn f [] (read-line)) (with-in-str \"ab\\nc\" [(f) (read-line)])" "[ab c]"
   ;; words that name what other threads do, as the line's own (vs-unit.c uses_it; every such word: `words` below)
   "(defn fold [f z xs] (if (empty? xs) z (recur f (f z (first xs)) (rest xs)))) (fold + 0 [1 2 3])" "6"
   "(defn f [agent m] [(str \"send it to \" agent) (:thread m)]) (f \"bond\" {:thread 1})" "[send it to bond 1]"
   ;; agents, promises and locks on the one thread a line has: in order, and a promise nobody delivers is waited for as long as was asked
   "(defn f [a] (send a inc) (send a * 10) (await a) @a) (f (agent 1))" "20"
   "(defn f [a s] (send a (fn [x] (swap! s conj :in) x)) (await a) (swap! s conj :out) @s) (f (agent 1) (atom []))" "[:in :out]"
   "(defn f [a b] (send a (fn [x] (send b + x) x)) (await a) (await b) @b) (f (agent 1) (agent 5))" "6"
   "(def a (agent [])) (defn f [x] (send a conj x)) (f 1) (f 2) (await a) @a" "[1 2]"
   "(defn f [p x] (deliver p x) (deliver p :late)) (let [p (promise)] (f p 1) @p)" "1"
   "(def p (promise)) (defn f [x] (deliver p (* 2 x))) (f 21) @p" "42"
   "(defn f [p] (deref p 20 :none)) (f (promise))" ":none"
   "(defn f [] (let [p (promise)] [(deref p 1 :none) (realized? p) (deliver p 2) (realized? p) (deref p 1 :none)])) (rest (rest (rest (f))))" "(true 2)"
   "(defn f [] (let [p (promise)] [(deref p 1 :none) (do (deliver p 2) (deref p 1 :none))])) (f)" "[:none 2]"
   "(defn f [o] (locking o (locking o 3))) (f :a)" "3"})

(deftest a-value-is-the-same-on-both-sides-of-a-definition
  (when packed?
    (let [d (made "across")]
      (doseq [[line out] across]
        (testing line
          (let [a (answer d line)]
            (is (= [0 out] [(:exit a) (:out a)]) (pr-str a))
            (is (not (str/includes? (:err a) "compiling this line")) (pr-str a))))))))

;; A DEFINITION THAT STARTS THREADS IS COMPILED WITH THE WHOLE LINE, for minutes: a line has one thread. MEASURED before (2026-12-26):
;; its text was searched for nineteen words, so a function of the line's own called fold, a string "send it", a `:thread` and an
;; argument named agent went that way too
(def words ["future" "future-call" "pmap" "pmap-sync" "thread-pmap" "thread-future" "pcalls" "pvalues" "fold" "agent" "send" "send-off" "send-via"
            "thread" "promise" "deliver" "await" "locking" "spawn"])
(def threads "lines whose definition uses the core's own, some beside an argument, a name or a text that says the same word"
  ["(defn f [xs] (let [g (fn [fold] (fold 1))] [(g inc) (fold + xs)])) (f [1 2 3])"
   "(defn f ([fold] (fold 1)) ([a xs] (fold a xs))) [(f inc) (f + [1 2])]"
   "(defn f [xs] (map (fn [future] (inc future)) (pmap inc xs))) (f [1 2])"
   "(defn f [future] (future 1)) (f inc)"
   "(defn f [xs] {:pre [(fold + xs)]} 1) (f [1])"
   "(defn f [{:keys [a] :or {a (fold + [1])}}] a) (f {})"
   "(defn f \"doc [fold]\" [xs] (fold + xs)) (f [1 2])"
   "(defn f [fold] (clojure.core/pmap fold [1])) (f inc)"
   "(def g (partial fold +)) (defn f [x] (g x)) (f [1 2])"
   "(defn g [xs] (fold + xs)) (defn fold [x] :mine) (g [1 2])"
   "(defn f [xs] (apply pmap [inc xs])) (f [1 2])"
   "(defn future [x] [x]) (defn g [] (future 2)) (g)"])

(deftest a-word-for-threads-is-no-thread
  (when packed?
    (let [d (made "words")]
      (doseq [w words
              [line out] [[(str "(defn f [] \"" w " it\") (f)") (str w " it")]
                          [(str "(defn f [m] (:" w " m)) (f {:" w " 1})") "1"]
                          [(str "(defn f [" w "] (str \"x\" " w ")) (f 1)") "x1"]
                          [(str "(defn " w " [x] [x]) (map " w " [1])") "([1])"]]]
        (testing line
          (let [a (answer d line)]
            (is (= [0 out] [(:exit a) (:out a)]) (pr-str a)))))
      (doseq [line threads]
        (testing line
          (let [a (answer d line 4)]
            (is (str/includes? (:err a) " needs threads for ") (pr-str a))))))))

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
      (testing "a working directory that is gone: the launcher says so before any line is read, as in the release before"
        (let [g (made "gone")
              a (h/proc-run ["sh" "-c" (str "cd '" g "' && rmdir '" g "' && '" vs-path "' -e '(try (slurp \"a.txt\") (catch Exception e :none))'")]
                            {:out :capture :err :capture :env {"XDG_CACHE_HOME" @cache}})]
          (is (= [71 ""] [(:exit a) (str (:out a))]) (pr-str a))
          (is (str/includes? (str (:err a)) "vs: the working directory: No such file or directory") (pr-str a)))))))

(deftest z-leaves-nothing (is (do (drop-dir!) (not (fs/directory? @dir)))))
