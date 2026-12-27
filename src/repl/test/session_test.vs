(ns session-test
  "The REPL engine without a terminal: vs.repl.session/eval-input, input text in, printed results out. Run with
   VS_TEST_DIR=vs/repl/test vs/bin/vs test -v (vs/repl/README.md).

   The first block ports the old engine's behavior cases (test/webview_rewrite/repl_comprehensive_test.pw.js, the
   browser REPL over the retired JS runtime: 23 tests) one for one, by name; the rest pins what the REPL adds — the
   session vars, read-error resilience, doc, namespaces, the journal."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.repl.session :as rs]
            [vs.repl.eval :as ev]))

(rs/install! [])
(def sess (atom (rs/new-session)))
(def outbuf (atom ""))

(defn run-all
  "evaluates text in the test session -> the results (maps)"
  [text]
  (reset! outbuf "")
  (let [[s2 rs] (rs/eval-input @sess "t" text (fn [s] (swap! outbuf str s)))]
    (reset! sess s2)
    rs))

(defn run1
  "evaluates text -> the printed result of its last form (an error as its message)"
  [text]
  (let [r (last (run-all text))] (or (:error r) (:printed r))))

(defn out [] @outbuf)

;; ── the old engine's cases (repl_comprehensive_test.pw.js) ──────────────────────────────────────────────────

(deftest arithmetic
  (is (= "3" (run1 "(+ 1 2)")))
  (is (= "42" (run1 "(- 100 58)")))
  (is (= "42" (run1 "(* 6 7)")))
  ;; Clojure's answer, a Ratio (UP1 A2, the numeric tower in a user namespace); the old JS engine's was 3.333…
  (is (= "10/3" (run1 "(/ 10 3)")))
  (is (= "1" (run1 "(mod 10 3)")))
  (is (= "42" (run1 "(inc 41)")))
  (is (= "42" (run1 "(dec 43)"))))

(deftest string-operations
  (is (= "\"hello world\"" (run1 "(str \"hello\" \" \" \"world\")")))
  (is (= "5" (run1 "(count \"hello\")")))
  (is (= "\"el\"" (run1 "(subs \"hello\" 1 3)")))
  (testing "a string counts, slices and indexes in chars at the prompt, as in a compiled program (UP1 A1)"
    (is (= "1" (run1 "(count \"é\")")))
    (is (= "\"él\"" (run1 "(subs \"héllo\" 1 3)")))
    (is (= "1" (run1 "(clojure.string/index-of \"é-b\" \"-\")")))
    (is (= "\"-b\"" (run1 "(let [s \"é-b\"] (subs s (clojure.string/index-of s \"-\")))")))
    ;; this line expected 2, the byte view, until 2026-12-25: the analyzer's own arm answers Java's 1 since 2026-11-15
    (is (= "1" (run1 "(.indexOf \"é-b\" \"-\")")) "a string's indexOf counts chars, as Java's")
    (is (= "1" (run1 "(.indexOf \"a-b\" \\-)")) "a char argument is its text")
    (is (= "\\é" (run1 "(nth \"aé\" 1)")))
    (is (= "[1 1 3]" (run1 "(mapv count [\"a\" \"é\" \"日本x\"])")))))

(deftest boolean-and-comparison
  (is (= "true" (run1 "(= 1 1)")))
  (is (= "false" (run1 "(= 1 2)")))
  (is (= "true" (run1 "(< 1 2)")))
  (is (= "false" (run1 "(> 1 2)")))
  (is (= "true" (run1 "(not false)")))
  (is (= "true" (run1 "(and true true)")))
  (is (= "true" (run1 "(or false true)"))))

(deftest keywords-and-nil
  (is (= ":hello" (run1 ":hello")))
  (is (= "nil" (run1 "nil")))
  (is (= "true" (run1 "true")))
  (is (= "42" (run1 "42")))
  (is (= "\"a string\"" (run1 "\"a string\""))))

(deftest vectors
  (is (= "3" (run1 "(count [1 2 3])")))
  (is (= "10" (run1 "(first [10 20 30])")))
  (is (= "(20 30)" (run1 "(rest [10 20 30])")))
  (is (= "20" (run1 "(nth [10 20 30] 1)")))
  (is (= "[1 2 3]" (run1 "(conj [1 2] 3)")))
  (is (= "[0 1 2 3 4]" (run1 "(vec (range 5))"))))

(deftest maps
  (is (= "2" (run1 "(count {:a 1 :b 2})")))
  (is (= "1" (run1 "(get {:a 1 :b 2} :a)")))
  ;; `keys` / `vals` answer Clojure's seqs. These rows pinned vectors while VS's answered them (2026-10-22, a
  ;; divergence then: vs/repl/REPL-DECISIONS.md §5); measured 2026-11-10 (D72), a compiled program and the REPL both
  ;; print `(:a :b)`, Clojure's answer, so the rows pin it
  (is (= "(:a :b)" (run1 "(keys {:a 1 :b 2})")))
  (is (= "(1 2)" (run1 "(vals {:a 1 :b 2})")))
  (is (= "true" (run1 "(= '(:a :b) (keys {:a 1 :b 2}))")))
  (is (= "{:a 1, :b 2}" (run1 "(assoc {:a 1} :b 2)")))
  (is (= "{:b 2}" (run1 "(dissoc {:a 1 :b 2} :a)"))))

(deftest sequences
  (is (= "(0 1 2 3 4)" (run1 "(range 5)")))
  (is (= "(2 3 4)" (run1 "(map inc [1 2 3])")))
  (is (= "(1 3 5)" (run1 "(filter odd? [1 2 3 4 5])")))
  (is (= "15" (run1 "(reduce + [1 2 3 4 5])")))
  (is (= "(0 1 2)" (run1 "(take 3 (range 10))")))
  (is (= "(3 4 5)" (run1 "(drop 3 (range 6))"))))

(deftest println-captures-output
  (is (= "nil" (run1 "(println \"hello from repl\")")))
  (is (= "hello from repl\n" (out))))

(deftest multiple-println
  (is (= ":done" (run1 "(do (println \"a\") (println \"b\") (println \"c\") :done)")))
  (is (= "a\nb\nc\n" (out))))

(deftest println-and-return-value-ordering
  ;; the output is written while the form runs; the value is returned after it — the host prints it last
  (is (= ":result" (run1 "(do (println :hi) :result)")))
  (is (= ":hi\n" (out))))

(deftest def-and-use-across-evals
  (run1 "(def x 42)")
  (is (= "42" (run1 "x")))
  (run1 "(def y (+ x 8))")
  (is (= "50" (run1 "y"))))

(deftest defn-and-call
  (is (= "#'user/square" (run1 "(defn square [n] (* n n))")))
  (is (= "49" (run1 "(square 7)")))
  (is (= "(1 4 9 16)" (run1 "(map square [1 2 3 4])"))))

(deftest atom-def-and-deref
  ;; skipped in the old suite ("deref returns Promise"): the stay-alive engine's atoms are the runtime's
  (run1 "(def counter (atom 0))")
  (run1 "(swap! counter inc)")
  (is (= "2" (run1 "(swap! counter inc)")))
  (is (= "2" (run1 "@counter"))))

(deftest undefined-symbol-error
  (is (= "Syntax error compiling: Unable to resolve symbol: undefined-symbol in this context"
         (run1 "undefined-symbol"))))

(deftest arity-error
  (is (= "15" (run1 "(+ 1 2 3 4 5)")))
  (run1 "(defn two [a b] a)")
  (is (str/starts-with? (run1 "(two 1)") "Execution error: Wrong number of args (1) passed to: user/two")))

(deftest type-error
  (is (not (str/blank? (run1 "(+ \"a\" 1)")))))

(deftest nested-let-bindings
  (is (= "3" (run1 "(let [a 1 b 2 c (+ a b)] c)")))
  (is (= "30" (run1 "(let [xs [1 2 3] n (count xs)] (* n 10))"))))

(deftest threading-macros
  (is (= "4" (run1 "(-> 1 inc inc inc)")))
  (is (= "30" (run1 "(->> (range 10) (filter odd?) (map inc) (reduce +))"))))

(deftest higher-order-functions
  (is (= "(1 4 9)" (run1 "(map (fn [x] (* x x)) [1 2 3])")))
  (is (= "(4 5)" (run1 "(filter (fn [x] (> x 3)) [1 2 3 4 5])")))
  (is (= "10" (run1 "(reduce (fn [acc x] (+ acc x)) 0 [1 2 3 4])"))))

(deftest conditionals
  (is (= "\"yes\"" (run1 "(if true \"yes\" \"no\")")))
  (is (= "\"no\"" (run1 "(if false \"yes\" \"no\")")))
  (is (= "\"yes\"" (run1 "(when true \"yes\")")))
  (is (= "\"b\"" (run1 "(cond (= 1 2) \"a\" (= 1 1) \"b\" :else \"c\")"))))

(deftest build-up-data-across-evals
  (run1 "(def users [{:name \"Alice\" :age 30} {:name \"Bob\" :age 25}])")
  (is (= "2" (run1 "(count users)")))
  (is (= "\"Alice\"" (run1 "(:name (first users))")))
  (is (= "(\"Alice\" \"Bob\")" (run1 "(map (fn [u] (:name u)) users)")))
  (is (= "(30 25)" (run1 "(map (fn [u] (:age u)) users)")))
  (is (= "55" (run1 "(reduce + (map (fn [u] (:age u)) users))"))))

(deftest rapid-sequential-evals
  (is (= (map str (range 1 11))
         (map (fn [i] (run1 (str "(+ " i " 1)"))) (range 10)))))

;; "repl history works" (Up / Down recall) is the line editor's: vs/term/test/lineedit_test.vs and the PTY suites
;; (vs/repl/test/pty_repl_test.py test_history_persists_across_sessions) cover it.

;; ── what the REPL adds ──────────────────────────────────────────────────────────────────────────────────────

(deftest session-vars
  (run1 "(+ 1 1)")
  (run1 "(+ 2 2)")
  (run1 "(+ 3 3)")
  (is (= "[6 4 2]" (run1 "[*1 *2 *3]")))
  (run1 "(throw (ex-info \"bad\" {:k 1}))")
  (is (= "\"bad\"" (run1 "(ex-message *e)")))
  (is (= "user" (run1 "*ns*"))))

(deftest vars-are-values
  (run1 "(defn vsq [n] (* n n))")
  (run1 "(map vsq [1 2])")
  (is (= "[(1 4) #'user/vsq]" (run1 "[*1 *2]")) "a var prints as #'ns/name inside a collection too")
  (run1 "(def vx 5)")
  (is (= "5" (run1 "@#'vx")))
  (is (= "5" (run1 "(var-get #'user/vx)")))
  (is (= "true" (run1 "(var? #'vx)")))
  (is (= "false" (run1 "(var? 5)")))
  (is (= "16" (run1 "(#'vsq 4)")) "calling a var calls its value")
  (is (= "3" (run1 "(deref (atom 3))"))))

(deftest one-input-many-forms
  (let [rs (run-all "(def m 1) (inc m) (nope) (+ m 10)")]
    (is (= 4 (count rs)))
    (is (= ["#'user/m" "2" nil "11"] (mapv :printed rs)))
    (is (str/includes? (:error (nth rs 2)) "Unable to resolve symbol: nope"))))

(deftest read-errors-are-printed-not-fatal
  (is (= "Syntax error reading source: EOF while reading, expected )" (run1 "(+ 1")))
  (is (= "Syntax error reading source: Unmatched delimiter: ]" (run1 "(+ 1 2]")))
  (is (= "Syntax error reading source: EOF while reading string" (run1 "\"abc")))
  (is (str/includes? (run1 "#=(+ 1 2)") "Unsupported reader macro #="))
  (is (str/includes? (run1 "{:a}") "even number of forms"))
  (is (= "3" (run1 "(+ 1 2)"))))

(deftest errors-are-printed-and-the-session-continues
  (is (= "Syntax error compiling: malformed let form" (run1 "(let [a])")))
  (is (str/starts-with? (run1 "(throw (ex-info \"boom\" {:a 1}))") "Execution error: boom\n{:a 1}"))
  ;; Clojure's ArithmeticException, thrown by the tower's quot (UP1 A2), carries no data map
  (is (= "Execution error: Divide by zero" (run1 "(quot 1 0)")))
  (is (= "\"caught: x\"" (run1 "(try (throw (ex-info \"x\" {})) (catch Exception e (str \"caught: \" (ex-message e))))")))
  (is (= "7" (run1 "(+ 3 4)"))))

(deftest stack-traces-name-the-frames
  (run1 "(defn inner [] (throw (ex-info \"deep\" {})))")
  (run1 "(defn outer [] (inner))")
  (let [e (run1 "(outer)")]
    (is (str/includes? e "at user/inner"))
    (is (str/includes? e "at user/outer"))))

(deftest fns-closures-recursion
  (is (= "3628800" (do (run1 "(defn fact [n] (if (<= n 1) 1 (* n (fact (dec n)))))") (run1 "(fact 10)"))))
  (is (= "[0 1 2]" (do (run1 "(defn g ([] 0) ([a] 1) ([a & more] (count more)))") (run1 "[(g) (g 1) (g 1 2 3)]"))))
  (is (= "[0 1 2]" (run1 "(loop [i 0 acc []] (if (< i 3) (recur (inc i) (conj acc i)) acc))")))
  (is (= "3" (run1 "(let [{:keys [a b]} {:a 1 :b 2}] (+ a b))")))
  (is (= "(11 12)" (run1 "(let [k 10] (map (fn [v] (+ v k)) [1 2]))")))
  (is (= "true" (run1 "(letfn [(ev? [n] (if (= n 0) true (od? (dec n)))) (od? [n] (if (= n 0) false (ev? (dec n))))] (ev? 10))"))))

(deftest doc-lookup
  (run1 "(defn sq \"Square.\" [n] (* n n))")
  (run1 "(doc sq)")
  (is (str/includes? (out) "user/sq\n([n])\n  Square."))
  (run1 "(doc map)")
  (is (str/includes? (out) "clojure.core/map"))
  (run1 "(doc not-a-thing)")
  (is (= "no doc for not-a-thing\n" (out))))

(deftest namespaces
  (is (= "nil" (run1 "(ns scratch.one)")))
  (is (= "scratch.one" (run1 "*ns*")))
  (is (= "#'scratch.one/v" (run1 "(def v 5)")))
  (run1 "(in-ns 'user)")
  (is (= "user" (run1 "*ns*")))
  (is (= "5" (run1 "scratch.one/v")))
  (is (= "\"ABC\"" (do (run1 "(require '[clojure.string :as s])") (run1 "(s/upper-case \"abc\")")))))

(deftest the-journal-round-trips
  (let [es [{:session "a" :ns "user" :text "(def x 1)" :kind ""}
            {:session "b1" :ns "my.ns" :text "(str \"x:y\" 12)\n(+ 1 2)" :kind ""}
            {:session "" :ns "user" :text "" :kind ""}
            {:session "c" :ns "user" :text "(ns f.g) (defn a [] (b)) (defn b [] 1)" :kind "file"}]]
    (is (= es (rs/journal-decode (rs/journal-encode es))))
    (is (= (pop es) (rs/journal-decode (subs (rs/journal-encode es) 0 (- (count (rs/journal-encode es)) 3))))
        "a truncated last record is dropped, not looped on")))

(deftest a-file-may-use-a-def-before-it
  ;; VS compiles a file whole: load-file / require / nREPL load-file evaluate a file's text in file mode, its
  ;; top-level defs declared before its first form runs (the file's own ns form keeps them)
  (let [[s2 rs] (rs/eval-input @sess "t" "(ns fwd.demo)\n(defn a [] (b 20))\n(defn b [x] (+ x 1))\n(a)"
                               (fn [_] nil) nil true)]
    (reset! sess (assoc s2 :ns "user"))
    (is (= ["nil" "#'fwd.demo/a" "#'fwd.demo/b" "21"] (mapv (fn [r] (or (:error r) (:printed r))) rs))))
  (is (= "21" (run1 "(fwd.demo/a)")))
  (is (str/starts-with? (run1 "(defn early [] (late))") "Syntax error compiling: Unable to resolve symbol: late")
      "an input typed at the REPL is not a file: Clojure's rule"))

(deftest finally-runs-on-every-way-out
  ;; the REPL runs a try's finally itself: core.vs prog--try-runtime skips the finally thunk when the try is left by an
  ;; exception (MEASURED on a3bf1a9e, compiled and in the REPL), and `binding` pops its frame from a finally
  (run1 "(def fin-log (atom []))")
  (is (= "Execution error: a" (run1 "(try (throw (ex-info \"a\" {})) (finally (swap! fin-log conj :a)))")))
  (is (= ":caught" (run1 "(try (throw (ex-info \"b\" {})) (catch :default e :caught) (finally (swap! fin-log conj :b)))")))
  (is (= "Execution error: c2" (run1 "(try (throw (ex-info \"c\" {})) (catch :default e (throw (ex-info \"c2\" {}))) (finally (swap! fin-log conj :c)))")))
  (is (= "1" (run1 "(try 1 (finally (swap! fin-log conj :d)))")))
  (is (= ":inner" (run1 "(try (try (throw (ex-info \"e\" {})) (finally (swap! fin-log conj :e1))) (catch :default x :inner) (finally (swap! fin-log conj :e2)))")))
  (is (= "[:a :b :c :d :e1 :e2]" (run1 "@fin-log")) "each finally ran once, in order"))

(deftest lazy-seq-at-the-prompt
  ;; `(lazy-seq body)` expands to `(lazy-seq* (fn* [] body))`; the REPL supplies `lazy-seq*` (the runtime's carrier,
  ;; core.vs) over the interpreted thunk. Before: `Unable to resolve symbol: lazy-seq* in this context`
  ;; (OUTPUT-CONTROL.md §11)
  (is (= "(1)" (run1 "(lazy-seq (cons 1 nil))")))
  (is (= "(1 2)" (run1 "(lazy-seq [1 2])")))
  (is (= "()" (run1 "(lazy-seq nil)")))
  (is (= "true" (run1 "(seq? (lazy-seq [1]))")))
  (is (= "nil" (run1 "(seq (lazy-seq nil))")))
  (testing "an infinite seq of interpreted steps, read as far as it is read"
    (run1 "(defn lz-nats [n] (lazy-seq (cons n (lz-nats (inc n)))))")
    (is (= "(0 1 2 3 4)" (run1 "(take 5 (lz-nats 0))")))
    (is (= "1000" (run1 "(nth (lz-nats 0) 1000)")))
    (is (= "(:a 0 1)" (run1 "(take 3 (cons :a (lz-nats 0)))"))))
  (testing "the body runs once, when the seq is first read"
    (run1 "(def lz-calls (atom 0))")
    (run1 "(def lz-one (lazy-seq (swap! lz-calls inc) (cons :x nil)))")
    (is (= "0" (run1 "@lz-calls")))
    (is (= ":x" (run1 "(first lz-one)")))
    (is (= "(:x)" (run1 "lz-one")))
    (is (= "1" (run1 "@lz-calls"))))
  (testing "a lazy map written with lazy-seq, over an infinite seq"
    (run1 "(defn lz-map [f s] (lazy-seq (when-let [s (seq s)] (cons (f (first s)) (lz-map f (rest s))))))")
    (is (= "1" (run1 "(first (lz-map inc (range)))")))
    (is (= "(11 12 13)" (run1 "(take 3 (lz-map inc (iterate inc 10)))")))))

;; ── UP1 A5 in the REPL: a var's metadata, root and bindings over the REPL's vars (vs.repl.eval var-mark-meta …) ──
;; MEASURED before: (:doc (meta #'f)) nil; alter-meta! reset-meta! bound? thread-bound? alter-var-root with-redefs-fn
;; ns-name the-ns all "Unable to resolve symbol"; *repl* a compile error
(deftest a5-vars-and-metadata
  (testing "a def's metadata"
    (run1 "(defn a5f \"adds one\" [x] (inc x))")
    (is (= "\"adds one\"" (run1 "(:doc (meta #'a5f))")))
    (is (= "([x])" (run1 "(:arglists (meta #'a5f))")))
    (is (= "a5f" (run1 "(:name (meta #'a5f))")))
    (is (= "\"user\"" (run1 "(str (:ns (meta #'a5f)))")))
    (run1 "(defn a5m [&form &env a] a)")
    (is (= "([a])" (run1 "(:arglists (meta #'a5m))")) "a macro's implicit params elided, as clojure.core's sigs"))
  (testing "alter-meta! / reset-meta!"
    (run1 "(def a5v 5)")
    (is (= "1" (run1 "(:k (alter-meta! #'a5v assoc :k 1))")))
    (is (= "1" (run1 "(:k (meta #'a5v))")))
    (is (= "{:z 2}" (run1 "(reset-meta! #'a5v {:z 2})")))
    (is (= "{:z 2}" (run1 "(meta #'a5v)"))))
  (testing "bound?, thread-bound?, alter-var-root, with-redefs-fn"
    (is (= "true" (run1 "(bound? #'a5v)")))
    (is (= "false" (run1 "(thread-bound? #'a5v)")))
    (is (= "6" (run1 "(alter-var-root #'a5v inc)")))
    (is (= "6" (run1 "a5v")))
    (is (= "16" (run1 "(alter-var-root #'a5v + 10)")))
    (is (= "42" (run1 "(with-redefs-fn {#'a5v 42} (fn [] a5v))")))
    (is (= "16" (run1 "a5v")) "with-redefs-fn puts the root back")
    (run1 "(def ^:dynamic *a5d* 1)")
    (is (= "[true 2]" (run1 "(binding [*a5d* 2] [(thread-bound? #'*a5d*) *a5d*])")))
    (is (= "[2 9]" (run1 "[(binding [*a5d* 2] (alter-var-root #'*a5d* (constantly 9)) *a5d*) *a5d*]"))
        "while bound, alter-var-root replaces the root the binding put aside; the binding still reads its own")
    (is (= "9" (run1 "*a5d*"))))
  (testing "namespaces and *repl*"
    (is (= "\"user\"" (run1 "(str (ns-name *ns*))")))
    (is (= "true" (run1 "*repl*")) "clojure.main's REPL binds *repl* true")))

;; *command-line-args*: MEASURED before (3bfc095ecd) "Unable to resolve symbol: hello.app/*command-line-args*" when a
;; required namespace read it at load time; clojure.main's REPL binds it nil
(deftest command-line-args-at-the-repl
  (testing "bound, nil, in user and in another namespace"
    (is (= "nil" (run1 "*command-line-args*")))
    (is (= "true" (run1 "(nil? (first *command-line-args*))")))
    (run1 "(ns cla-test-ns)")
    (is (= "\"world\"" (run1 "(or (first *command-line-args*) \"world\")")))
    (run1 "(in-ns 'user)")))

;; ── UP1 D1's def rows in the REPL: the analyzer wraps a def with no metadata as (do <def> (vs.core/prog-h-def-var! (var
;; name))), gives a def with no init the init (vs.core/prog-h-def-unbound (var name)), and defonce is a def whose init is
;; (vs.core/prog-h-defonce (var name) (fn [] expr)); vs.repl.eval compiles each over the REPL's own vars. MEASURED before
;; (bake 4): `(def v 5)` answered `Unable to resolve symbol: vs.core/prog-h-def-var!`, `(defonce po 1)` the same for
;; vs.core/prog-h-defonce
(deftest d1-def-rows
  (is (= "#'user/d1v" (run1 "(def d1v 5)")) "a def answers its var")
  (is (= "5" (run1 "d1v")))
  (is (= "#'user/d1u" (run1 "(def d1u)")) "a def with no init answers its var too")
  (run1 "(def d1k 3)")
  (is (= "#'user/d1k" (run1 "(def d1k)")))
  (is (= "3" (run1 "d1k")) "a def with no init keeps the root the var has, as Clojure's")
  (testing "defonce: (def name (vs.core/prog-h-defonce (var name) (fn [] expr))), its expr run only for a var with no root"
    (is (= "#'user/d1o" (run1 "(defonce d1o 1)")))
    (is (= "#'user/d1o" (run1 "(defonce d1o 2)")))
    (is (= "1" (run1 "d1o")) "defonce keeps the value the first one gave")
    (run1 "(def d1n nil)")
    (run1 "(defonce d1n 7)")
    (is (= "nil" (run1 "d1n")) "a root of nil is a root")
    (run1 "(def d1w)")
    (run1 "(defonce d1w 7)")
    (is (= "7" (run1 "d1w")) "a def with no init gives no root")
    (run1 "(declare d1c)")
    (run1 "(defonce d1c 7)")
    (is (= "7" (run1 "d1c")) "nor does a declare (Clojure's declare leaves the var unbound)")))

;; ── what a library's own source uses (2026-12-25) ────────────────────────────────────────────────────
;; each answered `Unable to resolve symbol …`, `Could not locate …` or a reader refusal before, at fdeb927f7de, and an
;; unseen `vs -e` with one took the compiled route, 80 s

(deftest rows-the-analyzer-emits
  (is (= "{:a 1, :b 2}" (run1 "(assoc {} :a 1 :b 2)")))
  (is (= ":circle" (run1 "(defmulti area :k) (defmethod area :c [_] :circle) (area {:k :c})")))
  (is (= "[:s \"x\"]" (run1 "(defprotocol PShow (pshow [x])) (extend-protocol PShow String (pshow [s] [:s s])) (pshow \"x\")"))))

(deftest arrays-in-a-session
  (is (= "[3 7]" (run1 "(let [a (into-array [1 7 2])] (aset a 0 3) [(aget a 0) (aget a 1)])")))
  (is (= "3" (run1 "(alength (to-array [1 2 3]))"))))

(deftest output-a-form-collects
  (is (= "\"x1\"" (run1 "(with-out-str (print \"x\") (print 1))")))
  (is (= "" (out)))
  (is (= "nil" (run1 "(printf \"%d-%s\" 5 \"a\")")))
  (is (= "5-a" (out)))
  (is (= "3" (run1 "(time (+ 1 2))")))
  (is (str/includes? (out) "Elapsed time: ")))

(deftest tagged-literals-and-namespaced-maps
  (is (= "#inst \"2020-01-02T00:00:00.000-00:00\"" (run1 "#inst \"2020-01-02\"")))
  (is (= "1" (run1 "(:q/a #:q{:a 1})"))))

(deftest java-classes-by-static-member-and-constructor
  (is (= "true" (run1 "(pos? (System/nanoTime))")))
  (let [cp @rs/classpath]
    (reset! rs/classpath ["/src"])
    (is (= "true" (run1 "(= String (clojure.lang.RT/classForName \"java.lang.String\"))")))
    (reset! rs/classpath cp))
  (is (= "1" (run1 "(.get (java.util.concurrent.atomic.AtomicLong. 1))"))))

(deftest a-text-stops-at-its-first-error
  (is (str/includes? (run1 "(load-string \"(def before-err 1) (nope-err) (println :after-err)\")") "Unable to resolve symbol: nope-err"))
  (is (= "" (out)))
  (is (= "1" (run1 "before-err"))))

(deftest a-declare-keeps-the-value
  (is (= "#'user/dk2" (run1 "(declare dk1 dk2)")))
  (is (= "7" (run1 "(def dk1 7) (declare dk1) dk1"))))

;; a fn node keeps the name it was given (program_runtime.vs $afnfin): the name was freed under the node, and a later
;; free of the fn that captured it dropped whatever block had taken its place
(deftest a-fn-node-keeps-its-name
  (is (= "#'user/fnl199" (run1 (apply str "(defmacro fnl [n] (list 'defn n ['a] 1))"
                                      (map (fn [i] (str "(fnl fnl" i ")")) (range 200))))))
  (is (= "[1 1]" (run1 "[(fnl0 0) (fnl199 0)]")))
  (is (= "#'user/fnm19" (run1 (apply str (map (fn [i] (str "(defprotocol FnP" i " (fnm" i " [a b c d]))")) (range 20))))))
  (is (= "[7 8]" (run1 (str "(extend-type Long FnP0 (fnm0 [a b c d] 7) FnP19 (fnm19 [a b c d] 8)) "
                            "[(fnm0 1 2 3 4) (fnm19 1 2 3 4)]")))))
