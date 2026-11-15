;; gaps: APF-2 · constraints: C5
;;
;; auto-defn — VSv1 1b37d45e:src/vs/macros.js:1831-1850 (auto_defn_; registry row macros.js:2233): like defn
;; (docstring + metadata map + multi-arity shapes supported) but the body forms are auto-walked. Oracle values
;; 1b37d45e:test/vs/auto_transducify_test.vs:118-128: sum-odd-squares 0 → 0, 2 → 1 (1^2), 4 → 10 (1+9), 6 → 35
;; (1+9+25).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `WALLED(compile rc 75: … Unable
;; to resolve symbol: auto-defn in this context)` (R3). Green on a builder carrying L11's analyzer rows; then moves
;; back to vs/test/vs/auto-parallel/.
(ns auto-parallel.auto-defn-transducifies-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-defn-transducifies-body
  (testing "auto-defn auto-transducifies the body"
    (auto-defn sum-odd-squares [n]
      (->> (range n) (map #(* % %)) (filter odd?) (reduce +)))
    (is (= 0 (sum-odd-squares 0)) "empty")
    (is (= 1 (sum-odd-squares 2)) "1^2 = 1")
    (is (= 10 (sum-odd-squares 4)) "1+9 = 10")
    (is (= 35 (sum-odd-squares 6)) "1+9+25 = 35")))
