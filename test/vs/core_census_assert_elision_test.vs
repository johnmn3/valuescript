;; CC-COR-ASSERT-ELISION — `assert` macro must honor `*assert*` (live bug).
;;
;; Contract (Clojure; the plan's New findings, CC-COR-ASSERT-ELISION, C10): `assert` honors `*assert*`.
;; Steps: (binding [*assert* false] (assert false "should be elided")) -- assert no throw.
;;   Then (assert false "should throw") -> throws AssertionError.
;; `*assert*` is PRESENT in VSv2 (dynamic var, kind 3, root true -- vs/src/vs/analyzer.vs:967, roster
;;   vs/src/vs/core_vars.vs:537); Clojure omits assertion checks when it is false. The macro that consults it is
;;   vs/src/vs/macros.vs expand-assert (L09 C10).
;; History: this file's first draft compared `caught`'s answer against the thunk's own value, which `caught` never
;;   answers, so the first assertion was unsatisfiable on every builder (corrected 2026-10-14, commit 3ec622698; the note in
;;   the deftest below). The file passes on the committed builder and on a member link (4/0, round 3).
(ns core-census-assert-elision-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(deftest assert-honors-assert-false
  (testing "with *assert* bound false, the check is omitted (Clojure semantics)"
    ;; `caught` answers :returned when the thunk returns (the thunk's own value is dropped), the exception when it throws:
    ;; the contract is "does not throw", i.e. :returned (the first draft compared against the thunk's value :no-throw, which
    ;; `caught` never answers -- the assertion was unsatisfiable on every builder, MEASURED 2026-10-14 on the committed
    ;; builder, chain15's gen2 and a member link: (binding [*assert* false] (assert false "x")) answers without a throw)
    (is (= :returned
           (caught (fn [] (binding [*assert* false] (assert false "should be elided")))))
        "binding *assert* false must elide the assertion")))

(deftest assert-throws-when-assert-true
  (testing "with *assert* true (the root), a false assert throws AssertionError"
    (is (true? *assert*) "*assert* root is true")
    (let [e (caught (fn [] (assert false "should throw")))]
      (is (not= :returned e) "it threw")
      (is (re-find #"Assert failed" (str (ex-message e)))))))
