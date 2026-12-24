;; long_buffer_blocks_test.vs — THE BIG BLOCK'S FLUSH (program_runtime.vs arr_big_flush, 2026-12-19): the blocks a
;; long buffer's growth lets go come back to the allocator while the program runs. Each call of `cnt` at 100,000 grows
;; its array twelve times and lets go of 2 MB; the batched toss flushes at 1,024 parked blocks, whatever their bytes.
;; MEASURED before (pair 3f989171cb966781): 300 calls took 114 fresh regions (67 -> 181) and ran 13.3 ns an element;
;; with the flush due at 8 parked blocks (VS_TALLY_FLUSH_T=8) none (60 -> 60) and 7.5 ns. The region counter only
;; grows (regions are claimed, never handed back), so a difference is regions the calls took.
(ns long-buffer-blocks-test
  (:require [clojure.test :refer [deftest is]]))

(defn cnt [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn mcnt [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i i)) (count m))))
(defn run [f reps n] (loop [r 0 s 0] (if (< r reps) (recur (inc r) (+ s (long (f n)))) s)))

(deftest a-vectors-buffer-blocks-come-back
  (run cnt 5 100000)
  (let [r0 (vs.core/rt-region-ctr)]
    (is (= 30000000 (run cnt 300 100000)))
    (is (<= (- (vs.core/rt-region-ctr) r0) 8) "300 calls take no more regions than the first few did")))

(deftest a-maps-table-blocks-come-back
  (run mcnt 5 16000)
  (let [r0 (vs.core/rt-region-ctr)]
    (is (= 1600000 (run mcnt 100 16000)))
    (is (<= (- (vs.core/rt-region-ctr) r0) 8))))

(deftest the-last-size-comes-back
  (run cnt 5 122877)
  (let [r0 (vs.core/rt-region-ctr)]
    (is (= 12287700 (run cnt 100 122877)))
    (is (<= (- (vs.core/rt-region-ctr) r0) 8))))
