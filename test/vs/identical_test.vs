(ns identical-test
  (:require [clojure.test :refer [deftest is testing]]))

;; sim-fixes-2 F1 (FIXES-dfound.md): `identical?` is reference identity for every value class, never a trip. A
;; program's identical? resolves to the program runtime's prog:identical? — JS `===` over the slab, vs-identical?'s
;; contract: a value with a block of its own (a collection, a fn, an atom) is identical only to that block; numbers,
;; strings, keywords, booleans and nil by value; NaN never. Before the fix a collection operand tripped
;; `RUN-TRIP form <k> vs.core/strict-equal?`, which broke the stdlib's `-undef?` / `-falsy?` readers.

(defn same? [a b] (identical? a b))   ;; through a call: no operand is a compile-time constant

(deftest collections-are-identical-only-to-themselves
  (let [m {:a 1} v [1 2] s #{:x} l (list 1 2) f (fn [x] x) a (atom 0)]
    (is (same? m m)) (is (same? v v)) (is (same? s s)) (is (same? l l)) (is (same? f f)) (is (same? a a))
    (is (identical? m m))
    (is (not (same? m {:a 2}))) (is (not (same? v [3 4]))) (is (not (same? m v)))
    (is (not (same? m nil))) (is (not (same? nil m)))
    (is (not (same? f (fn [y] y)))) (is (not (same? a (atom 1))))))

(deftest scalars-compare-by-value
  (is (same? 1 1)) (is (same? 2.5 2.5)) (is (same? :k :k)) (is (same? "ab" (str "a" "b")))
  (is (same? nil nil)) (is (same? true true)) (is (same? false false))
  (is (not (same? true false))) (is (not (same? 1 2))) (is (not (same? 1 "1")))
  (is (not (same? nil false))) (is (not (same? "ab" "abc"))))

(deftest nan-is-never-identical
  (let [nan (/ 0.0 0.0)] (is (not (same? nan nan)))))

(deftest the-stdlib-undefined-reader
  ;; src/vs/stdlib/{cf,http}: (identical? v js/undefined)
  (is (same? nil js/undefined))
  (is (not (same? {:a 1} js/undefined)))
  (is (not (same? (fn [] 1) js/undefined)))
  (is (not (same? "x" js/undefined))))
