;; gaps: APF-2 · constraints: C5 C2
;;
;; auto-par>> — VSv1 1b37d45e:src/vs/macros.js:1598-1605 (_rewindGroups par leg macros.js:1556-1578; registry row
;; macros.js:2231): like auto>> but parallel-safe groups (map / filter / remove / keep / mapcat / cat / replace) dispatch
;; across the worker pool through pmap-sync over 1024-chunks; stateful transducers fuse sequentially or split-merge
;; (C2). D1 values from the deleted VSv2-native fusor suites (a8f515179^:test/vs/auto-par-fuse/phase-4-tree-reduce-test.vs
;; section 1): (auto-par>> (range 100000) (map inc) (reduce +)) = 5000050000; (auto-par>> [1 2 3 4 5] (map inc) (filter
;; odd?)) = [3 5] (inc → [2 3 4 5 6], odd? → [3 5]; a five-element literal seed is under the cost gate, so this one is
;; the sequential shape's value — C11).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `WALLED(compile rc 75: … Unable
;; to resolve symbol: auto-par>> in this context)` (R3). Green on a builder carrying L11's analyzer rows; then moves
;; back to vs/test/vs/auto-parallel/.
(ns auto-parallel.auto-par-thread-last-parallel-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-par-thread-last-parallel
  (testing "auto-par>> dispatches parallel-safe groups, value-equal to sequential"
    (is (= 5000050000 (auto-par>> (range 100000) (map inc) (reduce +)))
        "D1: 1..100000 summed")
    (is (= [3 5] (vec (auto-par>> [1 2 3 4 5] (map inc) (filter odd?))))
        "map+filter, order preserved (a tiny literal seed: the cost gate's sequential shape)")
    (is (= (vec (->> (range 5000) (map inc) (filter odd?))) (vec (auto-par>> (range 5000) (map inc) (filter odd?))))
        "five chunks dispatched, order preserved")))
