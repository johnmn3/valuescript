;; long_loop_test.vs — P3 (wave 8, 2026-11-30): THE LONG LOOP of F1's indexed arm (macros.vs -f1-arm2) and the inline int edge
;; it tests each element with (jit_wasm.vs w5-emit-int-edge-test). Over a vector with a numeric F the site runs on longs while
;; the elements are ints and hands i, the accumulator, the flag and the counted states to the plain loop at the first element
;; that is not. Every expected value is Clojure 1.12's (JDK 21, this box, 2026-11-30): mixed long / Double / Ratio vectors, a
;; Ratio first, a Double seed, the two-arity reduce, take, take-while, longs past 65,535 and past i32, negatives, nil.
;; THE SITES SIT IN TOP-LEVEL DEFNS: the fused-fold walk does not enter is / are.
(ns long-loop-test
  (:require [clojure.test :refer [deftest is testing]]))

(def big (vec (range 100000)))
(def mixed [1 2 3 2.5 4 1/3 5 -7 70000 -70000])
(def huge [1 4294967296 3 -4294967296 70000])

(defn plus-map [v] (reduce + 0 (map (fn [x] (+ x 3)) v)))
(defn plus-inc [v] (reduce + 0 (map inc v)))
(defn plus-seed [v] (reduce + 0.5 (map inc v)))
(defn plus2 [v] (reduce + (map inc v)))
(defn plus-take [v] (reduce + 0 (take 5 (map inc v))))
(defn plus-take-while [v] (reduce + 0 (take-while #(< % 10) v)))
(defn max-dec [v] (reduce max 0 (map dec v)))
(defn min-dec [v] (reduce min 0 (map dec v)))
(defn xor-inc [v] (reduce bit-xor 0 (map inc v)))
(defn mul-inc [v] (reduce * 1 (map inc v)))
(defn minus-inc [v] (reduce - 0 (map inc v)))
(defn plus-keep [v] (reduce + 0 (keep identity v)))
(defn plus-odd [v] (reduce + 0 (filter odd? v)))

(deftest long-loop-longs
  (is (= 5000250000 (plus-map big)))
  (is (= 4294967295 (max-dec huge)))
  (is (= -70008 (xor-inc [1 2 3 70000 -5])))
  (is (= 1680024 (mul-inc [1 2 3 70000])))
  (is (= 70003 (plus-keep [1 nil 2 70000])))
  (is (= 4295037297 (plus-odd [1 2 3 70001 -5 4294967297])))
  (is (= 6 (plus-take-while [1 2 3 70000 4]))))

(deftest long-loop-hand-off
  (is (= 20.833333333328483 (plus-inc mixed)))
  (is (= 13/2 (plus-inc [1/2 1 2])))
  (is (= 70006.5 (plus-seed [1 2 70000])))
  (is (= 17.5 (plus-take [1 2 2.5 3 4 5 6])))
  (is (= -70001 (min-dec mixed)))
  (is (= -70007.5 (minus-inc [1 2 70000 0.5]))))

(deftest long-loop-two-arity
  (is (= 0 (plus2 [])))
  (is (= 6 (plus2 [5])))
  (is (= 20.833333333328483 (plus2 mixed))))
