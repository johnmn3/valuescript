;; gaps: RE-11 · constraints: L04/C8
;; vs-test-timeout: 180
(ns l04-c08-retired-status-is-a-live-extent-test
  "L04 C8 -- FAILS TODAY (R14: alloc_c15_audit answers 12 fields, walk accepts
   FREE/ALLOCATED only; R4: the counters row does not exist).

   Gap: RE-11. VSv1 epoch.js:267-275 (retireBlock: CAS ALLOCATED->RETIRED, then
   stamp), :290-327 (tryFreeRetired: status -> lock -> re-verify -> FREE ->
   coalesce); docs/epoch-gc/README.md:58-66 (RETIRED=2, RETIRED_EPOCH@24), :85-89
   invariants 3-6. The blob must be a replaced VALUE, not a root."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

;; In a linked program every `is` is two won CASes on the test driver's own result atoms, and each such write retires and
;; sweeps (an `is` between a retire and the sweep that is the point of the test frees the retired blocks early, or queues
;; the driver's own). So each shape drains the list first, then runs with NO `is` between its first read and its last;
;; every assertion follows it.
(defn- quiesce []
  (js/kr.retire_epoch_inc)
  (js/kr.retire_epoch_inc)
  (js/kr.retire_epoch_inc)
  (js/kr.retire_sweep))

(deftest a-retired-blob-is-counted-not-a-tiling-violation
  (testing "a retired class-15 blob is STATUS_RETIRED: counted, not bad, not tiling"
    (let [b (apply str (repeat 12000 "x"))
          m1 {:k b :j 1}
          m2 (assoc m1 :k "x")
          _ (quiesce)
          t0 (nth (js/kr.alloc_c15_audit) 12)
          e (js/kr.retire_begin_read)
          _ (js/kr.retire_epoch_inc)
          n (cg (js/kr.retire_diff_stats m1 m2) 0)
          _ (js/kr.retire_end_read e)
          audit (js/kr.alloc_c15_audit)
          _ (js/kr.retire_epoch_inc)
          _ (js/kr.retire_epoch_inc)
          swept (js/kr.retire_sweep)
          t1 (nth (js/kr.alloc_c15_audit) 12)]
      (is (pos? n) "the pair resolves dead nodes (the replaced blob)")
      (is (= 1 (- (nth audit 12) t0)) "one RETIRED descriptor")
      (is (= 0 (nth audit 8)) "no tiling violation")
      (is (= 0 (nth audit 6)) "not counted bad")
      (is (pos? swept) "the sweep frees after the margin")
      (is (= t0 t1) "no RETIRED descriptor remains"))))

(deftest two-consecutive-sweeps-free-exactly-once
  (testing "a retired block is freed exactly once across sweeps"
    (let [b (apply str (repeat 12000 "y"))
          m1 {:k b :j 2}
          m2 (assoc m1 :k "z")
          _ (quiesce)
          e (js/kr.retire_begin_read)
          _ (js/kr.retire_epoch_inc)
          n (cg (js/kr.retire_diff_stats m1 m2) 0)
          _ (js/kr.retire_end_read e)
          _ (js/kr.retire_epoch_inc)
          _ (js/kr.retire_epoch_inc)
          q0 (cg (cnt) 9)
          s1 (js/kr.retire_sweep)
          s2 (js/kr.retire_sweep)
          q1 (cg (cnt) 9)
          audit (js/kr.alloc_c15_audit)]
      (is (pos? n) "the pair resolves dead nodes")
      (is (= n s1) "first sweep frees the retired count")
      (is (= 0 s2) "second sweep frees nothing")
      (is (= 0 (- q1 q0)) "no refused entry")
      (is (= 0 (nth audit 8)) "no tiling violation"))))
