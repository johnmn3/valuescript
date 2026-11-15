;; gap_coll_c1b_reduce_comparator_test.vs — L08 C1 (GAP-COLL-1), the fixture path of every comparator test.
;;
;; reduce over a comparator-sorted accumulator. core.vs `prog-h-reduced?` asked every accumulator
;; (get acc :vs-type) to spot a Reduced marker; on a sorted-map-by whose comparator compares Longs, that `get`
;; reached the comparator with a keyword and threw "Cannot compare" (measured 2026-10-13 on the integrated builder:
;; (reduce (fn [m i] (assoc m i :v)) (sorted-map-by compare) [5 6]) throws at the second step; the same assoc chain
;; written out by hand does not). Clojure's reduce never reads the accumulator's keys. A throw inside a deftest walls
;; the whole file, so this contract has a file of its own.
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_c1b
(ns gap-coll-c1b-reduce-comparator-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest reduce-accumulates-a-comparator-sorted-map
  (testing "a custom comparator over Long keys survives reduce's per-step Reduced check"
    (let [m (reduce (fn [m i] (assoc m i :v)) (sorted-map-by compare) [5 6 7])]
      (is (= 3 (count m)))
      (is (= [5 6 7] (keys m))))
    (let [s (reduce conj (sorted-set-by (fn [a b] (compare b a))) [1 2 3])]
      (is (= [3 2 1] (vec s))))))
