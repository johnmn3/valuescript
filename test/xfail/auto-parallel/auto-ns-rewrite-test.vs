;; gaps: APF-2 · constraints: C5
;;
;; auto-ns — VSv1 1b37d45e:src/vs/macros.js:1852-1869 (auto_ns_; registry row macros.js:2234): the whole-namespace
;; rewrite — defn bodies get fused pipelines, nested call chains are unwound and re-threaded, simple for / doseq become
;; parallel maps, all ->> / -> become auto>> / auto>. Oracle values 1b37d45e:test/vs/auto_transducify_test.vs:181-205:
;; my-sum (range 10) = 25; my-transform (range 10) = 25; my-val = 30 (2,4,6,8,10); squares 5 = [0 1 4 9 16]
;; (auto-ns-for-rewrite; VSv2 keeps `for` lazy — VSv1's eager for→mapv would hang (take 3 (for [x (range)] x)) — and
;; a lazy seq of the squares is = to the vector).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `WALLED(compile rc 75: … Unable
;; to resolve symbol: auto-ns in this context)` (R3). Green on a builder carrying L11's analyzer rows; then moves
;; back to vs/test/vs/auto-parallel/.
(ns auto-parallel.auto-ns-rewrite-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-ns-whole-namespace-rewrite
  (testing "auto-ns rewrites defn bodies to fused pipelines"
    (auto-ns (defn my-sum [data] (->> data (map inc) (filter odd?) (reduce +))))
    (is (= 25 (my-sum (range 10))) "fused ->> in defn body"))
  (testing "auto-ns unwinds nested call chains"
    (auto-ns (defn my-transform [coll] (reduce + (filter odd? (map inc coll)))))
    (is (= 25 (my-transform (range 10))) "unwound and re-threaded"))
  (testing "auto-ns rewrites top-level def pipelines"
    (auto-ns (def my-val (->> (range 10) (map inc) (filter even?) (reduce +))))
    (is (= 30 my-val) "def pipeline fused"))
  (testing "auto-ns rewrites a simple for (the oracle's auto-ns-for-rewrite)"
    (auto-ns (defn squares [n] (for [x (range n)] (* x x))))
    (is (= [0 1 4 9 16] (squares 5)))))
