;; vs-test-timeout: 600
;; work: L15 host-interop · constraints: C4, C5 (REPL half), C6, C7 (REPL half), C11 (REPL half), C14 (REPL half).
;; Clojure/VSv1 citation: a string's methods answer what the
;; compiled path answers at the arities it serves (vs/src/vs/analyzer_scope.vs host-call-served?, ground.json h.c0/h.c1/h.c2),
;; an unserved method is the reflective vs.interop/invoke's (the catchable IllegalArgumentException
;; "No matching method <m> found taking <k> args for class java.lang.String", clojure.lang.Reflector), `type`/`class`
;; are vs.interop's, `(.. x (m a) n)` is Clojure's expansion.
;; REPL mode. The REPL's method table is vs.repl.vocab/served-methods, generated from analyzer_scope.vs's HOST-ARITIES block
;; (one table for both legs; scripts/check-js-roster holds them equal). The C24 REPL deftest (the core's task loop through
;; an evaluated form) is test/xfail/host-interop/hi_repl_timers_test.vs until a builder carries the loop.
(ns ^{:vs/repl true} hi-repl-methods-test
  "L15: the REPL path answers the compiled path's string methods, arity errors, interop, type/class, collection methods."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [g] (try (g) (catch :default e [:threw (ex-message e)])))

;; ev answers the evaluated value, or [:threw message] when it threw: an assertion on the value shows what was thrown
(defn- ev [s] (caught (fn [] (eval (read-string s)))))

;; ev! lets the exception through, for the deftests that catch it themselves
(defn- ev! [s] (eval (read-string s)))

(deftest hi-c4-served-methods-at-aot-arities
  (testing "every served string method answers, at each arity the compiled path serves"
    (is (= "bc" (ev "(.substring \"abc\" 1)")))
    (is (= "ab" (ev "(.substring \"abc\" 0 2)")))
    (is (= "bc" (ev "(.slice \"abc\" 1)")))
    (is (= "ab" (ev "(.slice \"abc\" 0 2)")))
    (is (= "abc" (ev "(.toLowerCase \"ABC\")")))
    (is (true? (ev "(.endsWith \"ab\" \"b\")")))
    (is (= 2 (ev "(.lastIndexOf \"aba\" \"a\")")))
    (is (= "bbb" (ev "(.replace \"aaa\" \"a\" \"b\")")))   ;; Java's: every occurrence (host_interop_g3_test.vs)
    (is (= "cbc" (ev "(.replace \"aba\" \\a \\c)")))
    (is (= "$&b$&" (ev "(.replace \"aba\" \"a\" \"$&\")")))
    (is (= \c (ev "(.charAt \"abc\" 2)")))
    (is (= 98 (ev "(.charCodeAt \"abc\" 1)")))
    (is (= 1 (ev "(.indexOf \"abc\" \"b\")")))
    (is (true? (ev "(.startsWith \"ab\" \"a\")")))
    (is (true? (ev "(.includes \"abc\" \"b\")")))))

(deftest hi-c4-dotdot-on-the-repl-path
  (testing "the .. forms expand to the same values as on the compiled path (G19's gate)"
    (is (= "a" (ev "(.. \"ABC\" (toLowerCase) (substring 0 1))")))
    (is (= "abc" (ev "(let [s \"ABC\"] (.. s toLowerCase))")))))

(deftest hi-c5-non-served-arity-is-illegal-argument-repl
  (testing "a served name at an arity the compiled path does not serve is Clojure's catchable IllegalArgumentException"
    (doseq [[form want] [["(.slice \"abc\")" "No matching field found: slice for class java.lang.String"]
                         ;; (String's 1-argument toLowerCase is toLowerCase(Locale): Clojure calls it; 2 arguments match none)
                         ["(.toLowerCase \"ABC\" 1 2)" "No matching method toLowerCase found taking 2 args for class java.lang.String"]
                         ["(.substring \"abc\")" "No matching field found: substring for class java.lang.String"]]]
      (let [e (try (ev! form) nil (catch :default e e))]
        (is (= "java.lang.IllegalArgumentException" (:vs-type e)) (str form " -> " (pr-str e)))
        (is (= want (ex-message e)) form)))))

(deftest hi-c6-unserved-methods-through-interop-repl
  (testing "an unserved method on a string reaches vs.interop, as on the compiled path"
    (is (= "ABC" (ev "(.toUpperCase \"abc\")")))
    (is (= "a" (ev "(.trim \" a \")")))
    (is (= ["a" "b"] (vec (ev "(.split \"a,b\" \",\")")))))
  (testing "an unknown method is the reflective IllegalArgumentException"
    (let [r (ev "(.frobnicate \"abc\" 1)")]
      (is (and (vector? r) (re-find #"No matching method frobnicate found taking 1 args" (str (second r)))) (pr-str r)))))

(deftest hi-c6-type-and-class-repl
  (testing "type and class are vs.interop's"
    (is (= "java.lang.String" (:name (ev "(class \"a\")"))))
    (is (= "java.lang.Long" (:name (ev "(type 1)"))))
    (is (true? (ev "(instance? String \"a\")")))))

(deftest hi-c7-collection-methods-repl
  (testing "(.count c) (.nth v i) (.get m k) answer Clojure's count/nth/get"
    (is (= 3 (ev "(.count [1 2 3])")))
    (is (= 2 (ev "(.nth [1 2 3] 1)")))
    (is (= 1 (ev "(.get {:a 1} :a)")))
    (is (= 2 (ev "(.count #{1 2})")))))

(deftest hi-c11-getbytes-repl
  (testing "the byte model under its Clojure spelling"
    (is (= [104 -61 -87] (vec (ev "(.getBytes \"hé\" \"UTF-8\")"))))))

(deftest hi-c14-date-repl
  (testing "the java.util.Date shim is composed into the REPL's program"
    (is (= 0 (ev "(.getTime (java.util.Date. 0))")))))
