;; gaps: APF-3 APF-4 · constraints: C1
;;
;; C1: for every parallel-safe transducer and every size in l06-sizes, (=>> coll xf…), (=> coll xf…), (pmap f coll)
;; and (pmap-sync f coll) answer the same elements in the same order as the serial x>> / x> / map / mapv reference —
;; the D1 contract of the deleted VSv2-native fusor ("value equality with the sequential reference",
;; a8f515179^:test/vs/auto-par-fuse/phase-4-tree-reduce-test.vs:1-25) and VSv1's chunk/concat shape (chunks built in
;; input order, partials concatenated in chunk order, 1b37d45e:src/vs/thread.js:1275-1335). The last deftest reads
;; the dispatch counters: a two-chunk input spawns one future per chunk, a one-chunk input takes the serial branch
;; once. Its mesh half is vs/wasm-threads/tests/progs/l06_par_equals_serial.vs (run.py row l06-c1-par-equals-serial-mesh).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): the values are right there
;; (=>> is pmap-sync over 1024-chunks, R5/R6 of the sub-plan re-measured green), but the file compiles against
;; l06-par-stats, whose js/kr.par_* rows no builder carries yet; it goes green on a builder carrying L06's core.vs
;; and then moves to vs/test/vs/auto-parallel/.
(ns l06-c1-par-equals-serial-test
  (:require [clojure.test :refer [deftest is testing]]
            [l06-fixtures :refer [l06-data l06-sizes]]
            [l06-par-stats :refer [l06-par-stats l06-par-reset!]]))

(deftest l06-c1-par-thread-last-equals-serial
  (doseq [n l06-sizes]
    (let [d (l06-data 1 n)]
      (is (= (vec (x>> d (map inc))) (vec (=>> d (map inc)))) (str "map n=" n))
      (is (= (vec (x>> d (filter odd?))) (vec (=>> d (filter odd?)))) (str "filter n=" n))
      (is (= (vec (x>> d (remove odd?))) (vec (=>> d (remove odd?)))) (str "remove n=" n))
      (is (= (vec (x>> d (keep #(when (odd? %) (* 2 %))))) (vec (=>> d (keep #(when (odd? %) (* 2 %))))))
          (str "keep n=" n))
      (is (= (vec (x>> d (mapcat (fn [x] [x x])))) (vec (=>> d (mapcat (fn [x] [x x]))))) (str "mapcat n=" n))
      (is (= (vec (x>> (map vector d) cat)) (vec (=>> (map vector d) cat))) (str "cat n=" n))
      (is (= (vec (x>> d (replace {1 :one 2 :two}))) (vec (=>> d (replace {1 :one 2 :two})))) (str "replace n=" n))
      (is (= (vec (x>> d (map inc) (filter odd?) (mapcat (fn [x] [x x])))) (vec (=>> d (map inc) (filter odd?) (mapcat (fn [x] [x x])))))
          (str "map+filter+mapcat n=" n)))))

(deftest l06-c1-par-thread-first-equals-serial
  (doseq [n l06-sizes]
    (let [d (l06-data 1 n)]
      (is (= (vec (x> d (map inc))) (vec (=> d (map inc)))) (str "map n=" n))
      (is (= (vec (x> d (filter odd?))) (vec (=> d (filter odd?)))) (str "filter n=" n))
      (is (= (vec (x> d (remove odd?))) (vec (=> d (remove odd?)))) (str "remove n=" n))
      (is (= (vec (x> d (keep #(when (odd? %) (* 2 %))))) (vec (=> d (keep #(when (odd? %) (* 2 %))))))
          (str "keep n=" n))
      (is (= (vec (x> d (mapcat (fn [x] [x x])))) (vec (=> d (mapcat (fn [x] [x x]))))) (str "mapcat n=" n))
      (is (= (vec (x> (map vector d) cat)) (vec (=> (map vector d) cat))) (str "cat n=" n))
      (is (= (vec (x> d (replace {1 :one 2 :two}))) (vec (=> d (replace {1 :one 2 :two})))) (str "replace n=" n)))))

(deftest l06-c1-pmap-equals-map
  (doseq [n l06-sizes]
    (is (= (vec (map inc (l06-data 2 n))) (vec (pmap inc (l06-data 2 n)))) (str "pmap n=" n))))

(deftest l06-c1-pmap-sync-equals-mapv
  (doseq [n l06-sizes]
    (is (= (mapv inc (l06-data 3 n)) (pmap-sync inc (l06-data 3 n))) (str "pmap-sync n=" n))))

(deftest l06-c1-random-sample-bounds
  ;; a distinct input, so "an order-preserving subsequence" is exactly (filter (set r) d); 10,000 draws at 0.5 land
  ;; within 3,000..7,000 (forty standard deviations)
  (let [d (vec (range 10000))
        r (vec (=>> d (random-sample 0.5)))]
    (is (< 3000 (count r) 7000))
    (is (= r (vec (filter (set r) d))))))

(deftest l06-c1-dispatch-observed
  (testing "a two-chunk input spawns one future per chunk"
    (l06-par-reset!)
    (=>> (l06-data 1 1025) (map inc))
    (is (= 2 (first (l06-par-stats)))))
  (testing "a one-chunk input takes the serial branch once"
    (l06-par-reset!)
    (=>> (l06-data 1 1024) (map inc))
    (is (= [0 1] (l06-par-stats)))))
