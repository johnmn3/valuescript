;; gaps: RE-1 RE-2 RE-7 · constraints: L04/C1
;; vs-test-timeout: 180
(ns l04-c01-committed-write-retires-test
  "L04 C1 -- FAILS TODAY (R1: [[0 0 11 0 0 0] 0]; R4: js/kr.retire_counters RUN-TRIP).

   Gap: RE-1, RE-2, RE-7. VSv1: every won CAS incremented the epoch, collected the
   dead offsets into the retire queue, and freed them in the flush two epochs later
   (core.js:3885-3917, epoch.js:290-327). VSv2 today: rt_run nominates candidates
   and discards the table (retire.vs:1284) -- nothing reaches the retired list.

   Every nothing-freed assertion is paired with a positive retired count, so no
   test can pass vacuously under a leak (audit RE-2 test_quality)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

(deftest an-explicit-pair-retires-its-dead-nodes
  (testing "a committed write puts its dead nodes on the retired list; none freed at retire time"
    (let [m1 (zipmap (range 100) (range 100))
          m2 (reduce (fn [m k] (assoc m k :changed)) m1 (range 10))
          c0 (cnt)
          e (js/kr.retire_begin_read)]
      (js/kr.retire_epoch_inc)
      (let [n (cg (js/kr.retire_diff_stats m1 m2) 0)]
        (is (pos? n) "the pair resolves dead nodes")
        (js/kr.retire_end_read e)
        (let [c1 (cnt)]
          (is (= [n 0 n 0]
                 [(- (cg c1 1) (cg c0 1))
                  (- (cg c1 2) (cg c0 2))
                  (- (cg c1 0) (cg c0 0))
                  (- (cg c1 5) (cg c0 5))])
              "retired +n, freed-now 0, list-n +n, overflow 0"))))))

(deftest ten-statement-swaps-retire-and-free-nothing-now
  (testing "ten statement swaps retire their dead nodes; the writes free nothing"
    (let [a (atom (zipmap (range 100) (range 100)))
          c0 (cnt)]
      (dotimes [i 10] (swap! a assoc i :changed))
      (let [c1 (cnt)
            retired (- (cg c1 1) (cg c0 1))
            freed-now (- (cg c1 2) (cg c0 2))
            swept (- (cg c1 3) (cg c0 3))
            listed (- (cg c1 0) (cg c0 0))]
        (is (>= retired 9) "the first write's old is the mark and is skipped; the rest retire")
        (is (= 0 freed-now) "no immediate free on a committed write")
        (is (= retired (+ swept listed)) "every retired block is swept by a later write or still listed")
        ;; B2 (audit of 4cea6776c) -- the write path CALLS the sweep (VSv1's post-write flush, core.js:3892-3917). The
        ;; equation above holds with swept 0 if nothing ever sweeps, so this is the assertion that turns red when
        ;; $aretire's (kernel/retire_sweep) call goes: swept is incremented only inside retire_sweep, and this test never
        ;; calls it. Write k (k >= 2) retires stamp c+k while holding the pin at c+k-1; the sweep frees stamp <= c+k-3,
        ;; so write 5's sweep frees write 2's blocks and ten swaps reach it five times over.
        (is (pos? swept) "the write path sweeps: the earlier writes' blocks cleared the margin and were freed by later writes")
        (is (pos? (- (cg c1 7) (cg c0 7))) "retire_sweep ran from the write path (the sweeps counter)")))))

(deftest the-retired-list-counts-overflow-never-frees
  (testing "1,300 explicit retires under one pin: nothing freed, nothing overflows"
    (let [c0 (cnt)
          e (js/kr.retire_begin_read)]
      (dotimes [i 1300]
        (let [m1 {:a i :b (+ i 1) :c (+ i 2)}
              m2 (assoc m1 :a :changed)]
          (js/kr.retire_diff_stats m1 m2)))
      (js/kr.retire_end_read e)
      (let [c1 (cnt)]
        (is (= [0 0]
               [(- (cg c1 2) (cg c0 2))
                (- (cg c1 5) (cg c0 5))])
            "freed-now 0, overflow 0 -- the cap is the region's capacity, 1,300 cycles never fill it")
        (is (= (- (cg c1 0) (cg c0 0)) (- (cg c1 1) (cg c0 1)))
            "list-n tracks retired exactly")))))

;; re_m1b's other half, restored (audit M12): a FULL retired list leaks over use-after-free and counts it. VSv1 had no
;; such arm (its queue was a JS array); the kernel's list is a claimed 1 MB region of 8-byte entries, RT_RETIRED_CAP =
;; 131,070 entries ((1 MB - 16) / 8: the region's last 8 bytes hold the hold ledger's base, retire.vs RT_RETIRED_CAP), so 1,300 retires never fill it and the first round's 1,300-over-1,280 shape cannot.
;; A block is queued at most ONCE (the QUEUED mark, retire.vs round 5, B1: a second retire of a block already on the
;; list is REFUSED, counted in `refused`, and adds no entry), so the list can only be filled with DISTINCT blocks: each
;; call retires a FRESH 2,500-element list (a root and 2,500 nodes, all under the 2,560-entry candidate table, so every
;; one is queued) against nil, and ~53 calls reach the cap. A list, not a map or a vector: a compiled program frees
;; nothing it builds (no collector), so what each call's construction costs is kept for the life of the run -- measured
;; here, building a 3,000-key map costs ~62 MB of slab and a 100,000-element vector ~140 MB (the slab is exhausted after
;; ~31 maps), against ~3 MB for a 2,500-element list. Under the pin nothing may be freed or swept, so the entries all
;; stay. (A class-15 block is refused twice by its RETIRED descriptor -- retire.vs rt_retire_mark,
;; retire_class15_proof_test.vs (d); no blob is in this shape.) The drain sweeps every listed block once, stale 0.
(deftest a-full-retired-list-leaks-and-counts
  (testing "past the cap an enqueue is refused, counted, and the block is never freed"
    (let [c0 (cnt)
          e (js/kr.retire_begin_read)]
      (js/kr.retire_epoch_inc)
      (loop [calls 0]
        (when (and (= (cg (cnt) 5) (cg c0 5)) (< calls 200))
          ;; a fresh old list per call: its dead blocks are ones no earlier call queued
          (js/kr.retire_diff_stats (apply list (range 2500)) nil)
          (recur (inc calls))))
      (let [c1 (cnt)
            overflow (- (cg c1 5) (cg c0 5))
            retired (- (cg c1 1) (cg c0 1))
            listed-now (cg c1 0)]
        (is (pos? overflow) "the over-cap arm ran: enqueues past the cap are counted")
        (is (= 131070 listed-now) "the list holds exactly its region's capacity")
        (is (= retired (+ (- listed-now (cg c0 0)) overflow))
            "every resolved block is on the list or counted as overflow -- none is lost")
        (is (= [0 0] [(- (cg c1 2) (cg c0 2)) (- (cg c1 3) (cg c0 3))])
            "freed-now 0 and swept 0: nothing is freed while the list is full and the pin is held")
        ;; one fresh pair after the list is full: every one of its dead nodes is leaked and counted
        (let [f1 (zipmap (range 20) (range 20))
              f2 (assoc f1 0 :changed)
              n (nth (js/kr.retire_diff_stats f1 f2) 0)
              c2 (cnt)]
          (is (pos? n) "the fresh pair resolves dead nodes")
          (is (= [n n 0 0 listed-now]
                 [(- (cg c2 5) (cg c1 5)) (- (cg c2 1) (cg c1 1)) (- (cg c2 2) (cg c1 2)) (- (cg c2 3) (cg c1 3))
                  (cg c2 0)])
              "its blocks are all overflow, none listed, none freed")
          (js/kr.retire_end_read e)
          (dotimes [_ 3] (js/kr.retire_epoch_inc))
          ;; the drain: every listed entry is either freed (the first copy of a block) or dropped as already gone (a
          ;; duplicate); the overflowed blocks were never on the list, so no sweep can touch them
          (let [s (js/kr.retire_sweep)
                c3 (cnt)]
            (is (pos? s) "the sweep frees the distinct listed blocks")
            (is (= 131070 (+ (- (cg c3 3) (cg c2 3)) (- (cg c3 4) (cg c2 4))))
                "swept + stale account for every one of the 131,070 listed entries, and for nothing else")
            (is (= 0 (cg c3 0)) "the list is empty after the drain")
            (is (= 0 (js/kr.retire_sweep)) "a second sweep finds nothing")))))))
