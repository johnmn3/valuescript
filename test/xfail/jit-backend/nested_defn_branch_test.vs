;; gaps: JIT-03 · constraints: L12/C1
(ns vs.jit-backend-nested-defn-branch-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 C1 (JIT-03), the hoist divergence (round 3): a nested defn binds its var when the form that holds it RUNS — not when
;; the file is compiled. Clojure interns the var at compile time and leaves it unbound until the def executes.
;; JVM Clojure 1.12.0 (measured 2026-10-14, these forms in a .clj under clojure.main): before `hz-later` runs,
;; [(bound? #'hz1) (bound? #'hz2) (bound? #'hz3) (bound? #'hz4)] -> [false false false false]; after it runs,
;; [(bound? #'hz4) (hz4 0)] -> [true 4]. The same for every conditional spelling below (cond, case, and, or, a branch under
;; a let): unbound until the branch runs, and a branch that runs binds it and its calls answer.
;; Before round 3, program_runtime.vs $lfhoist / $def_hoist lifted a nested non-capturing fn def out of its frame to a
;; top-level def of the same form, so its var bound when the form started whatever branch ran. Round 3 (ruling,
;; ledger "L12 ROUND 2b LANDED ... RULING (hoist)"): a fn def nested below a BRANCH (an if / when / cond / case / and / or
;; arm, a catch) or a FN BODY stays in its frame — $lf_walk's cd flag, $lf_child_cd — binds when it runs, and every call of
;; its name goes through the var ($rd_mark, the path a capturing def takes). A straight-line nested defn (do / let / loop /
;; try body) keeps the hoist and the direct call: probe-nested-defn-direct.sh and nested_defn_straight_test.vs.
;; Extension of the ruling, measured: a defn in a fn body (hz4) is var-bound as well — the fn body runs only when called,
;; and this file pins hz4 as Clojure answers it. The corpus (vs/src/**/*.vs, 390 files) has 0 nested defns of any kind and
;; vs/test has 3 (cc_auto_04/06, inside a macro call), so the extension costs no call site.
;; A call of a name before its def ran: Clojure throws IllegalStateException "Attempting to call unbound fn: #'<ns>/hz1".
;; Round 4 (the unbound-var arm of THE LINK, boot.vs; same error as `(declare zz) (zz 1)`, unbound_call_test.vs): the call goes
;; through the var, finds no binding, and throws it, catchably — `unbound-call-throws-before-the-branch-runs` below.

(when false (defn hz1 [a] 1))
(when false (defn hz2 ([a] 1) ([a b] 2)))
(if false (defn hz3 [a] 3) nil)
(defn hz-later [] (defn hz4 [a] 4))
(cond false (defn hc1 [a] 1) :else nil)
(case 2 1 (defn hc2 [a] 2) nil)
(and false (defn hc3 [a] 3))
(or true (defn hc4 [a] 4))
(let [t false] (when t (defn hc5 [a] 5)))

;; the branch runs: the var binds at that point and its calls answer
(when true (defn hr1 [a] (inc a)))
(when true (defn hr2 [n] (if (zero? n) :done (hr2 (dec n)))))
(if true (defn hr3 ([a] 1) ([a b] 2)) nil)
(cond true (defn hr4 [a] (* a 2)) :else nil)
(def hr-later-ran (atom false))
(defn hr-later [] (when true (defn hr5 [a] (+ a 5))) (reset! hr-later-ran true))

(deftest unexecuted-branch-leaves-var-unbound
  (testing "a defn under a branch that does not run leaves its var unbound (single-arity, multi-arity, if)"
    (is (= [false false false] [(bound? (var hz1)) (bound? (var hz2)) (bound? (var hz3))]))))

(deftest unexecuted-branch-spellings-leave-var-unbound
  (testing "cond, case, and, or and a branch under a let"
    (is (= [false false false false false]
           [(bound? (var hc1)) (bound? (var hc2)) (bound? (var hc3)) (bound? (var hc4)) (bound? (var hc5))]))))

(deftest unbound-call-throws-before-the-branch-runs
  (testing "a call of a branch-nested defn's var before its branch ran: Clojure's catchable IllegalStateException, any arity, any spelling"
    (is (= "Attempting to call unbound fn: #'vs.jit-backend-nested-defn-branch-test/hz1"
           (try (hz1 0) (catch IllegalStateException e (ex-message e)))))
    (is (= "Attempting to call unbound fn: #'vs.jit-backend-nested-defn-branch-test/hz2"
           (try (hz2 0 0) (catch Exception e (ex-message e)))))
    (is (= "Attempting to call unbound fn: #'vs.jit-backend-nested-defn-branch-test/hc3"
           (try (hc3 0) (catch Exception e (ex-message e)))))
    (is (= :unbound (try (hz4 0) (catch IllegalStateException e :unbound))))))

(deftest defn-in-defn-body-binds-when-called
  (testing "a defn inside a defn body binds when the outer fn runs"
    (is (= false (bound? (var hz4))))
    (hz-later)
    (is (= [true 4] [(bound? (var hz4)) (hz4 0)]))))

(deftest executed-branch-binds-and-answers
  (testing "a branch that runs binds the var; the fn answers by name, recursively, with two arities, under cond"
    (is (= [true 2] [(bound? (var hr1)) (hr1 1)]))
    (is (= :done (hr2 3)))
    (is (= [1 2] [(hr3 0) (hr3 0 0)]))
    (is (= 8 (hr4 4)))))

(deftest branch-inside-fn-body-binds-when-it-runs
  (testing "a defn under a branch inside a fn body: unbound, then bound and answering after the fn ran"
    (is (= false (bound? (var hr5))))
    (hr-later)
    (is (= [true @hr-later-ran 7] [(bound? (var hr5)) @hr-later-ran (hr5 2)]))))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-nested-defn-branch-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
