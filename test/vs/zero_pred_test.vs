(ns zero-pred-test
  (:require [clojure.test :refer [deftest is testing]]))

;; zero? is NUMERIC (Clojure: (zero? 0.0) => true; (= 0 0.0) => false is a
;; separate, correct fact). MEASURED 2026-09-10 before the fix: (zero? 0.0)
;; answered false because the JS-leg intrinsic compared a tagged float with
;; `=== 0` and the wasm-leg arm gapped an f64 to match it.
(deftest zero-pred-numeric
  (testing "integers"
    (is (zero? 0) "0")
    (is (not (zero? 1)) "1")
    (is (not (zero? -1)) "-1"))
  (testing "floats"
    (is (zero? 0.0) "0.0")
    (is (zero? -0.0) "-0.0")
    (is (not (zero? 0.5)) "0.5")
    (is (not (zero? -2.25)) "-2.25"))
  (testing "computed values"
    (let [a 3 b 3]
      (is (zero? (- a b)) "(- 3 3)")
      (is (zero? (- 1.5 1.5)) "(- 1.5 1.5)")
      (is (not (zero? (+ a 0.5))) "(+ 3 0.5)"))))
