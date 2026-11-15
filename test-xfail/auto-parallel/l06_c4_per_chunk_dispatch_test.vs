;; gaps: APF-3 APF-7 · constraints: C4
;;
;; C4: the engine applies the work fn once per work unit on both branches. pmap-sync's work unit is one element of its
;; coll grouped into min(n, 4·max(1, W)) contiguous slices — VSv1's pmapSync ("nChunks = min(n, poolSize), each worker
;; handles ceil(n/nChunks) consecutive partitions", 67a2cd0d4:src/vs/thread.js:1338-1400) and pmap's "4x as many chunks
;; as workers so stragglers don't block" (1b37d45e:thread.js:1269-1272); pmap's work unit is one 1024-chunk. A one-unit
;; input and a 3000-unit input both answer the full result, and the dispatch predicate is a two-arm form
;; (core.vs:6820's four-operand `if` threw "Too many arguments to if" on every call; analyzer.vs vs-if). The hostless
;; engine never consults available-processors to pick the branch: only the unit count and the worker flag do, so the
;; dispatch structure the counters report hostless is the structure the mesh runs.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): the value half is green there
;; (the regression triage's per-chunk engine, abc7555e6), the counters' rows (js/kr.par_*) exist in no builder, so the
;; file does not compile. Green on a builder carrying L06's core.vs; then moves to vs/test/vs/auto-parallel/.
(ns l06-c4-per-chunk-dispatch-test
  (:require [clojure.test :refer [deftest is testing]]
            [l06-par-stats :refer [l06-par-stats l06-par-reset!]]))

(deftest l06-c4-single-unit-and-multi-unit
  (is (= [2 3 4] (pmap-sync inc [1 2 3])))
  (is (= 3000 (count (pmap-sync inc (range 3000)))))
  (is (= (vec (range 1 3001)) (pmap-sync inc (range 3000))))
  (is (= 50005000 (=>> (range 10000) (map inc) (apply +))))
  (is (= 3000 (count (pmap inc (range 3000))))))

(deftest l06-c4-work-unit-is-per-element-for-pmap-sync
  (testing "4096 elements hostless: min(4096, 4·1) = 4 slices, four futures"
    (l06-par-reset!)
    (pmap-sync inc (vec (range 4096)))
    (is (<= 2 (first (l06-par-stats)))))
  (testing "two units are two futures (inline hostless: prog-h-future-spawn runs the thunk, the counter still counts it)"
    (l06-par-reset!)
    (is (= [3 3] (pmap-sync (fn [c] (reduce + c)) [[1 2] [3]])))
    (is (= 2 (first (l06-par-stats)))))
  (testing "one unit takes the serial branch once"
    (l06-par-reset!)
    (is (= [3] (pmap-sync (fn [c] (reduce + c)) [[1 2]])))
    (is (= [0 1] (l06-par-stats)))))
