(ns nameset-cross-form-custody-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.analyzer-scope :as asc]))

;; THE PIN (l24-d1, 2026-10-27): the analyzer's own custody chain as a program — a VAR-held ns context whose defs are
;; added in SEPARATE top-level forms, every top-level form's scope tossed between them. A name set the template's
;; `-nameset-add` stores into with a raw frame store (the pre-L24 records of vs.analyzer-scope) dies with the storing
;; form: MEASURED on a builder linked from main's records + core.vs scoped (c71e577f): `after-1 true`, then the second
;; top-level add traps `out of bounds memory access` in `-nameset-probe` — the set itself is gone, var hold or not.
;; With vs.analyzer-scope's records minted by the current builder (its stores through leg:r.ss) the chain holds.
;; fix-min9's pin (`nameset_frame_store_custody_test.vs`) covers the in-form loop; this one covers the form boundary,
;; which is where the analyzer loses its defs set between two top-level forms (eval-ir-fix-stageb-readings, q2).

(def nsc (asc/nsc-new nil))
(asc/nsc-add-def! nsc "alpha")
(asc/nsc-add-def! nsc "beta")
(def churn (loop [i 0 v []] (if (< i 300) (recur (+ i 1) (conj v (str "x" i))) v)))
(asc/nsc-add-def! nsc "gamma")

(deftest defs-added-in-separate-top-level-forms-stay
  (testing "three adds across three top-level forms with allocation churn between them: every name reads back"
    (is (= 300 (count churn)))
    (is (true? (asc/nsc-defs-has? nsc "alpha")))
    (is (true? (asc/nsc-defs-has? nsc "beta")))
    (is (true? (asc/nsc-defs-has? nsc "gamma")))
    (is (false? (asc/nsc-defs-has? nsc "absent-name")))))

(deftest defs-added-inside-the-test-still-join
  (testing "a fourth add from inside a deftest body joins the same set"
    (asc/nsc-add-def! nsc "delta")
    (is (true? (asc/nsc-defs-has? nsc "delta")))
    (is (true? (asc/nsc-defs-has? nsc "alpha")))))
