(ns negative-literal-link-test
  "Pin (w10 work 1, 2026-09-27): a program holding the literal -8, -16 or -24 — the three 8-aligned
   i32 constants for which `v + 24` wraps — trapped `out of bounds` in THE LINK before it ran:
   boot.wat $lk_leafp tested the leaf bound after the +24, so the wrapped sum passed and the constant
   was loaded as an address (MEASURED on the shipped artifact e2101c4c: `(println -8)`, `(+ -8 1)`,
   `[-16]` each compile rc 134). The bound is tested first now."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest the-three-wrapping-constants-link-and-run
  (testing "each constant as a literal operand"
    (is (= -7 (+ -8 1)))
    (is (= -15 (+ -16 1)))
    (is (= -23 (+ -24 1))))
  (testing "their neighbours, which never wrapped, answer as before"
    (is (= -31 (+ -32 1)))
    (is (= -6 (+ -7 1)))
    (is (= 9 (+ 8 1)))))

(deftest the-constants-as-values
  (testing "held, compared, and printed"
    (let [x -8 y -16 z -24]
      (is (= -48 (+ x y z)))
      (is (< z y))
      (is (< y x))
      (is (= "-8" (str x))))))
