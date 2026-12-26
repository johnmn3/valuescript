;; the front is compiled on VS's own core, and so is its test (2026-12-25: on the default core this file's compile took THE
;; SESSION and passed the 600 s bound; on VS's own it is THE WINDOWED COMPILE, as the front's)
;; vs-test-core: vs
(ns vs.cli-deps-test
  "The Clojure CLI's class path, run in the front (vs.main.deps, vs.main.clj): local-folder fixtures, no network. Every
   expected value is the answer of the stock `clojure` 1.12.1.1550 over the same files (2026-12-24), its Maven entries
   left out by giving no root deps."
  (:require [clojure.test :refer [deftest testing is]]
            [clojure.string :as str]
            [vs.main.clj :as clj]
            [vs.main.deps :as deps]
            [vs.main.read :as rd]))

(def dir "/test/vs/main/fixtures-deps")

(defn- basis [aliases]
  (deps/with-context {:env {} :pwd (str dir "/app") :err (fn [_] nil) :now 0}
    (fn [] (deps/create-basis {:root nil :user nil :project "deps.edn" :aliases aliases :args {:trace true}}))))

(deftest the-class-path-is-clojures
  (is (= ["src" (str dir "/lib-b/src") (str dir "/lib-c/src")] (:classpath-roots (basis []))))
  (testing "an alias's extra paths come first; its override moves a library's folder"
    (is (= ["dev" "src" (str dir "/lib-b/src") (str dir "/lib-c/old")] (:classpath-roots (basis [:dev :old])))))
  (is (= [(str "x/b " dir "/lib-b") (str "  . x/c " dir "/lib-c")] (vec (deps/tree-lines (:trace (meta (:libs (basis [])))))))))

(deftest maven-orders-versions
  (doseq [[a b n] [["1.10" "1.9" 1] ["1.0-alpha1" "1.0" -1] ["1.0" "1.0.0" 0] ["1.0-SNAPSHOT" "1.0" -1] ["2.0.rc1" "2.0-beta9" 1]
                   ["1.0-1" "1.0" 1] ["1.0.x" "1.0.1" -1]
                   ["0010" "10" 0] ["1.0-é.9" "1.0-é.10" -1] ["1.0-é—.2" "1.0-é—.2" 0]]]
    (is (= n (let [c (deps/compare-versions a b)] (cond (pos? c) 1 (neg? c) -1 :else 0))) (str a " against " b))))

;; two poms that differ in é, ë and — only (names, a comment, CDATA, profile ids and a property); `-Stree` of `clojure`
;; prints the same three libraries for both
(deftest a-poms-characters-of-several-bytes-lose-nothing
  (let [libs (fn [d] (deps/with-context {:env {} :pwd dir :err (fn [_] nil) :now 0}
                       (fn [] (let [m (deps/local-pom (str dir "/" d) {})] [(:g m) (:a m) (:v m) (mapv (juxt :g :a :v) (:deps m))]))))
        want ["my" "lib" "1" [["commons-io" "commons-io" "2.20.0"] ["org.apache.commons" "commons-lang3" "3.20.0"]
                              ["org.threeten" "threetenbp" "1.6.8"]]]]
    (is (= want (libs "pom-plain")))
    (is (= want (libs "pom-accent")))))

(deftest a-git-repositorys-folder-is-gitlibs-own
  (doseq [[url d] [["https://me:pw@host:8443/a/b.git/" "https/host/a/b"] ["ssh://git@host/~me/b.git" "ssh/host/_TILDE_me/b"]
                   ["git@host:josé/rep" "ssh/host/josé/rep"] ["github.com:a/../b" "ssh/github.com/a/_DOTDOT_/b"]
                   ["file:///home/josé/—/rep" "file/home/josé/—/rep"] ["../josé/rep" "file/REL/_DOTDOT_/josé/rep"]
                   ["https://host/josé/b—c.git" "https/host/josé/b—c"]]]
    (is (= d (deps/clean-url url)) url)))

(deftest exec-calls
  ;; the function and its arguments, as clojure.run.exec reads them: :exec-args, then the pairs, then a last map
  (let [call (fn [argmap & args] (select-keys (clj/exec-call {:mode :exec :args (vec args)} {:argmap argmap} (fn [] "")) [:fn :args :error]))
        am (:argmap (basis [:dev :run]))]
    (is (= {:fn 'app.core/go :args {:a 1 :m {:k 2}}} (call am)))
    (is (= {:fn 'app.core/go :args {:a 2 :m {:k 3} :z 9}} (call am ":a" "2" "[:m :k]" "3" "{:z 9}")))
    (is (= {:fn 'app.other/f :args {:a 1 :m {:k 2}}} (call am "o/f")))
    (is (= {:error "No function found on command line or in :exec-fn"} (call {} ":a" "1")))))

(deftest an-uncaught-error-is-reported-as-clojures
  ;; the messages are clojure.main 1.12.1's own (ex-triage, ex-str) of the same throwables with no stack (2026-12-24)
  (let [report (fn [via spec] (clj/error-report (pr-str {:trace {:via via :trace []} :spec spec})))
        message (fn [via] (first (report via nil)))]
    (is (= "Execution error (ExceptionInfo) at (REPL:1).\nboom\n"
           (message [{:type 'clojure.lang.ExceptionInfo :message "boom" :data {:a 1}}])))
    (testing "the last cause names it; Exception and RuntimeException are left out"
      (is (= "Execution error (IllegalStateException) at (REPL:1).\ninner\n"
             (message [{:type 'clojure.lang.ExceptionInfo :message "outer" :data {}} {:type 'java.lang.IllegalStateException :message "inner"}])))
      (is (= "Execution error at (REPL:1).\nplain\n" (message [{:type 'java.lang.Exception :message "plain"}])))
      (is (= "Execution error (NullPointerException) at (REPL:1).\nnull\n" (message [{:type 'java.lang.NullPointerException}]))))
    (testing "a spec error is the explanation the program printed, at its caller"
      (is (= "Execution error - invalid arguments to user/f at (a.clj:7).\n\"a\" - failed: int? at: [:n]\n"
             (first (report [{:type 'clojure.lang.ExceptionInfo :message "no"
                              :data {:clojure.spec.alpha/problems [{}] :clojure.spec.alpha/fn 'user/f
                                     :clojure.spec.test.alpha/caller {:file "a.clj" :line 7}}}]
                            "\"a\" - failed: int? at: [:n]\n")))))
    (is (= [:clojure.main/message :clojure.main/triage :clojure.main/trace]
           (vec (keys (second (report [{:type 'java.lang.Exception}] nil))))))))

(deftest where-an-error-report-goes
  (is (= "file" (clj/report-target nil "" {})))
  (is (= "none" (clj/report-target nil "" {"COHOST_MAIN_REPORT" "none"})))
  (is (= "stderr" (clj/report-target nil "a=b\nclojure.main.report=stderr" {"COHOST_MAIN_REPORT" "none"})))
  (is (= "file" (clj/report-target "file" "clojure.main.report=stderr" {"COHOST_MAIN_REPORT" "none"}))))

(deftest the-front-prints-as-clojure-pprint-does
  ;; clojure.pprint 1.12.1's own text of each (2026-12-25; 8,000 generated values at both margins agreed on the JVM)
  (is (= "{:a 1, :b [1 2]}\n" (clj/pretty (array-map :a 1 :b [1 2]) nil)))
  (is (= "#:x{:a 1}\n" (clj/pretty {:x/a 1} {:ns-maps true})))
  (is (= (str "{:clojure.main/message\n \"Execution error (ExceptionInfo) at user/eval1 (REPL:1).\\ne\\n\",\n"
              " :clojure.main/trace {:via [{:type E, :message \"e\"}], :trace []}}\n")
         (clj/pretty (array-map :clojure.main/message "Execution error (ExceptionInfo) at user/eval1 (REPL:1).\ne\n"
                                :clojure.main/trace (array-map :via [(array-map :type 'E :message "e")] :trace []))
                     nil)))
  (testing "72 characters stay on the line, 73 do not"
    (let [v (fn [n] ["a" (apply str (repeat n "b"))])]
      (is (= 1 (count (str/split-lines (clj/pretty (v 64) nil)))))
      (is (= 2 (count (str/split-lines (clj/pretty (v 65) nil))))))))

(deftest every-form-of-an-e-prints
  ;; clojure.main -e prints each form's value that is not nil; a def's is its var
  (let [n (fn [s] (count (re-seq #"\(prn vs--v\)" (rd/printed-forms s))))]
    (is (= 3 (n "1 2 :c")))
    (is (= 1 (n "(require 'x) (x/y)")))
    (is (str/includes? (rd/printed-forms "(def zz 3)") "#'zz"))
    (is (= 0 (n "(+ 1 2")))))

(deftest an-error-before-the-program-is-reported
  (is (= "Execution error (FileNotFoundException) at (REPL:1).\nx.clj (No such file or directory)\n"
         (first (clj/error-report (clj/thrown-text 'java.io.FileNotFoundException "x.clj (No such file or directory)"))))))

;; clojure 1.12.1's own lines for the same text in a file x.clj (2026-12-25)
(deftest a-compile-error-is-clojures-syntax-error
  (let [log (fn [msg form] (str "vs: session compile of /t/x.clj produced no p.rec\nvs: compile: session: E row fails the compile: E 1 1 2 13315 7889 2818 "
                                msg "\nvs: compile: session: form " (pr-str form) "\nV 5 0 47 13078 7649 3050 -\n"))
        zzz "Unable to resolve symbol: zzz in this context"
        head (fn [name text form] (first (str/split-lines (first (clj/error-report (clj/compile-error (log zzz form) [{:name name :text text}]))))))]
    (doseq [[at text form] [["x.clj:0:0" "\n\nzzz\n" "zzz"]
                            ["x.clj:2:3" "(let [a 1]\n  (+ a\n   zzz))\n" "(let [a 1]\n  (+ a\n   zzz))"]
                            ["x.clj:1:1" "(def x [1\n   zzz])\n" "(def x [1\n   zzz])"]
                            ["x.clj:2:1" "\n(-> zzz\n  inc)\n" "(-> zzz\n  inc)"]
                            ["x.clj:2:1" "(println 1)\n(let [q 1]\n  {:a [zzz]})\n" "(let [q 1]\n  {:a [zzz]})"]
                            ["x.clj:2:2" "(f \"zzz\" \\( zzz-a ; zzz\n (g zzz))" "(f \"zzz\" \\( zzz-a ; zzz\n (g zzz))"]]]
      (is (= (str "Syntax error compiling at (" at ").") (head "x.clj" text form)) text))
    (testing "-e's text has no file; its form is found inside what prints its value"
      (is (= "Syntax error compiling at (REPL:1:3)." (head nil "  (+ 1 zzz)" "(let [vs--v (+ 1 zzz)\n] (when (some? vs--v) (binding [*print-namespace-maps* true] (prn vs--v))))"))))
    (testing "a symbol the form does not spell (a macro's): the file, and no line"
      (is (= "Syntax error compiling at (x.clj:0:0)." (head "x.clj" "(println 1)\n(my-macro 2)" "(my-macro 2)"))))
    (testing "a form no source holds has no place, and none is made up"
      (is (= "Syntax error compiling at (REPL:1)." (head "x.clj" "(println 1)" "(println zzz)"))))
    (is (= (str "Syntax error compiling at (x.clj:1:1).\n" zzz "\n") (first (clj/error-report (clj/compile-error (log zzz "(f zzz)") [{:name "x.clj" :text "(f zzz)"}])))))
    (testing "the windowed compile's X row names no form: the symbol's one place, else 0:0 of the one file it is in"
      (let [x (fn [msg & texts] (first (clj/error-report (clj/compile-error (str "V 78 354 929\nV 79 457 945\nX 2 0 945 " msg "\n")
                                                                          (map (fn [t] {:name "syn.clj" :text t}) texts)))))]
        (is (= (str "Syntax error compiling at (syn.clj:2:1).\n" zzz "\n") (x zzz "(println \"one zzz\")\n(println zzz) ; zzz\n")))
        (is (= (str "Syntax error compiling at (syn.clj:0:0).\n" zzz "\n") (x zzz "zzz")))
        (is (= (str "Syntax error compiling at (syn.clj:0:0).\n" zzz "\n") (x zzz "(fn [zzz] zzz)\n(println zzz)\n" "(ns other)")))
        (is (= (str "Syntax error compiling at (REPL:1).\n" zzz "\n") (x zzz "(f zzz)" "(g zzz)")))
        (is (= "Syntax error compiling at (syn.clj:0:0).\nToo many arguments to if\n" (x "Too many arguments to if" "(if 1 2 3 4)")))
        (is (= "Syntax error compiling at (REPL:1).\nToo many arguments to if\n" (x "Too many arguments to if" "(if 1 2 3 4)" "(ns other)")))
        (testing "a row that names its form: the log holds the form's text"
          (is (= (str "Syntax error compiling at (syn.clj:3:1).\n" zzz "\n")
                 (first (clj/error-report (clj/compile-error (str "V 78 354 929\nX 2 81 945 " zzz "\nvs: compile: session: form " (pr-str "(println zzz)") "\n")
                                                             [{:name "syn.clj" :text "(ns s)\n(fn [zzz] zzz)\n(println zzz)\n"}]))))))))
    (is (nil? (clj/compile-error "vs: compile: session: the runtime crashed\n" [])))
    (is (nil? (clj/compile-error "X 5 0 0 a/b: cannot link: unresolved callee, called in c/d\n" [])))))

(deftest a-reported-runs-stderr-streams-around-the-frame
  (let [text "{:trace {:via [{}]}}"
        frame (str clj/report-opens text clj/report-closes)
        run (fn [chunks] (let [[out held] (reduce (fn [[out held] c] (let [[now held] (clj/report-split (str held c))] [(str out now) held])) ["" ""] chunks)
                               [text more] (clj/report-take held)]
                           [text (str out more)]))
        cuts (fn [s] (set (map (fn [i] (run [(subs s 0 i) (subs s i)])) (range (inc (count s))))))]
    (testing "the frame that ends the stream is taken out, wherever the reads cut it"
      (is (= #{[text "before\n"]} (cuts (str "before\n" frame))))
      (is (= #{[text (str frame "x")]} (cuts (str frame "x" frame)))))
    (testing "the program's own text is printed as it is: a frame with more after it, one cut short, a lone U+001E"
      (doseq [s [(str "a" frame "after") (str "a" clj/report-opens "{:trace 1") (str clj/report-opens clj/report-closes) "a\u001evs-rep" "\u001e\u001e"
                 (str clj/report-opens "hello " clj/report-closes)]]
        (is (= #{[nil s]} (disj (cuts s) nil)) (pr-str s))))
    (testing "nothing else waits: a line, a partial line, an opening that no report follows"
      (is (= ["line\npart" ""] (clj/report-split "line\npart")))
      (is (= [(str clj/report-opens "hello") ""] (clj/report-split (str clj/report-opens "hello")))))
    (is (nil? (try (clj/error-report "{:trace 5}") (catch :default _ nil))))))

(deftest a-reader-error-names-its-place
  ;; the lines are Clojure 1.12's own for these files. MEASURED before (2026-12-25): "X 1 0 785 EOF while reading,
  ;; expected ) (line 132, col 5)", the line counted over the prelude and the program
  (let [head (fn [cause rest sources]
               (str/split-lines (first (clj/error-report (clj/compile-error (str "V 5 0 47\nX 1 0 785 " cause " (line 132, col 5)\n"
                                                                                 (when rest (str "vs: compile: session: rest " rest "\n")))
                                                                            sources)))))
        own (fn [name text] {:name name :text text :own true})
        eof "EOF while reading, expected )"]
    (doseq [[text cause rest line said]
            [["(println 1)\n(foo" eof "0 \"\"" "3:1" "EOF while reading, starting at line 2"]
             ["(println 1)\n(foo\n" eof "0 \"\"" "3:1" "EOF while reading, starting at line 2"]
             ["(println 1)\n(let [a 1\n      b (inc" eof "0 \"\"" "4:1" "EOF while reading, starting at line 3"]
             ["(println 1)\n(println \"abc\nx" "EOF while reading string" "0 \"\"" "4:1" "EOF while reading string"]
             ["(println 1)\n(println 2))\n(println 3)\n" "Unmatched delimiter: )" "14 \")\"" "2:13" "Unmatched delimiter: )"]
             ["(println 1)\n(foo ]\n" "Unmatched delimiter: ]" "2 \"]\"" "2:7" "Unmatched delimiter: ]"]]]
      (is (= [(str "Syntax error reading source at (x.clj:" line ").") said] (head cause rest [(own "x.clj" text)])) text))
    (testing "in the source it is in: an -i file before a script, and stdin, which has no name"
      (let [a "(f))\n" b "(g)\n(h))\n"]
        (is (= "Syntax error reading source at (a.clj:1:5)." (first (head "Unmatched delimiter: )" (str (+ 2 1 (count b)) " \")\"") [(own "a.clj" a) (own "b.clj" b)]))))
        (is (= "Syntax error reading source at (b.clj:2:5)." (first (head "Unmatched delimiter: )" "2 \")\"" [(own "a.clj" a) (own "b.clj" b)]))))
        (is (= "Syntax error reading source at (REPL:2:5)." (first (head "Unmatched delimiter: )" "2 \")\"" [(own nil b)]))))))
    (testing "a place that is not known is not said"
      (doseq [[rest ss] [[nil [(own "x.clj" "(f))")]] ["1 \"]\"" [(own "x.clj" "(f))")]] ["1 \")\"" [{:text "(f))" :own true :eval true}]] ["1 \")\"" []]]]
        (is (= ["Syntax error reading source at (REPL:1)." "Unmatched delimiter: )"] (head "Unmatched delimiter: )" rest ss)))))
    (let [report (second (clj/error-report (clj/compile-error (str "X 1 0 785 Unmatched delimiter: ) (line 132, col 5)\nvs: compile: session: rest 1 \")\"\n") [(own "d/x.clj" "(f))")])))]
      (is (= {:clojure.error/phase :read-source :clojure.error/line 1 :clojure.error/column 5 :clojure.error/source "x.clj"
              :clojure.error/path "d/x.clj" :clojure.error/cause "Unmatched delimiter: )"}
             (:clojure.main/triage report))))))
