;; gaps: APF-2 · constraints: C5
;;
;; auto-walk — VSv1 1b37d45e:src/vs/macros.js:1633-1818 (_autoWalk / _autoWalkInner; registry row macros.js:2232):
;; walks the form tree replacing ->> / -> with auto>> / auto-par>> / auto> (inside defn bodies, lets, vectors),
;; inner loop bodies stay sequential (_autoWalkSeq prevents nested pmap deadlocks). Oracle values
;; 1b37d45e:test/vs/auto_transducify_test.vs:93-116: (->> (range 50) (map inc) (filter odd?) (reduce +)) = 625
;; (1..50, 25 odds, sum = 25^2); plain code unchanged (43); the nested-lets case: data (range 20), step1 = (map inc)
;; (filter even?) → 2 4 … 20, step2 = (map #(* % %)) (reduce +) = 4+16+…+400 = 1540.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `WALLED(compile rc 75: … Unable
;; to resolve symbol: auto-walk in this context)` (R3). Green on a builder carrying L11's analyzer rows; then moves
;; back to vs/test/vs/auto-parallel/.
(ns auto-parallel.auto-walk-rewrites-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-walk-rewrites-threading-forms
  (testing "auto-walk rewrites ->> to the fused version, leaves other code alone"
    (auto-walk
      (let [result (->> (range 50) (map inc) (filter odd?) (reduce +))]
        (is (= 625 result) "auto-walk ->> pipeline"))))
  (testing "auto-walk preserves non-pipeline code"
    (auto-walk
      (let [x 42
            y (+ x 1)]
        (is (= 43 y) "plain code unchanged"))))
  (testing "auto-walk handles ->> inside nested lets (the oracle's auto-walk-nested-lets)"
    (auto-walk
      (let [data (range 20)
            step1 (->> data (map inc) (filter even?))
            step2 (->> step1 (map #(* % %)) (reduce +))]
        (is (= 1540 step2) "two pipelines in sequence")))))
