;; gaps: RE-2 · constraints: L04/C4
;; vs-test-timeout: 300
(ns l04-c04-sweep-cost-is-o-retired-test
  "L04 C4 -- FAILS TODAY (R4: the ring-slots counter does not exist; R11 O(epoch)).

   Gap: RE-2. VSv1 eve/epoch.js:219-232 scans from lastSwept, :447 setLastSwept
   after a productive sweep; js-parity.md O-5. Method: the kstat counter ring-slots
   (slots retire_min_safe_epoch visited, cumulative) -- deterministic, no timing."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

(deftest the-ring-scan-is-amortized-constant-per-write
  (testing "1,000 statement swaps visit O(1) ring slots each, not O(epoch)"
    (let [a (atom (zipmap (range 100) (range 100)))]
      (dotimes [_ 1000] (js/kr.retire_epoch_inc))
      ;; The first sweep after a long idle stretch catches the floor up to the epoch once -- O(epochs elapsed), paid a
      ;; single time (VSv1's setLastSwept after a productive sweep). Ten priming swaps take it; the measured window is
      ;; the steady state. Kernel-direct model of this exact shape (kernel.wasm, no pin but the writer's own): 2 slots
      ;; per write; WITHOUT the priming the 1,001-slot catch-up scan lands in the window and the total is 2,998 of 3,000.
      (dotimes [i 10] (swap! a assoc :prime i))
      (let [k0 (cg (cnt) 6)
            s0 (cg (cnt) 7)]
        (dotimes [i 1000] (swap! a assoc :k i))
        (let [slots (- (cg (cnt) 6) k0)
              sweeps (- (cg (cnt) 7) s0)]
          (is (pos? slots)
              "the write path computes min_safe at all (retire_min_safe_epoch visits at least the writer's own slot)")
          (is (pos? sweeps) "retire_sweep ran from the write path")
          (is (<= slots 3000)
              "box condition: one process, no pins; at most 3 slots per write"))))))

(deftest an-empty-list-sweep-scans-no-slot
  (testing "a sweep over an empty retired list visits no ring slot"
    ;; the previous test's last two writes are still listed (the margin): drain them so the list really is empty,
    ;; and say so -- a sweep over a non-empty list DOES compute min_safe
    (dotimes [_ 3] (js/kr.retire_epoch_inc))
    (js/kr.retire_sweep)
    (is (= 0 (cg (cnt) 0)) "precondition: the retired list is empty")
    (let [k0 (cg (cnt) 6)]
      (js/kr.retire_sweep)
      (is (= 0 (- (cg (cnt) 6) k0))
          "no min_safe computation when the list is empty"))))

(deftest a-pinned-old-reader-bounds-the-scan
  (testing "a pinned old reader bounds every scan to the pinned slot"
    (let [a (atom (zipmap (range 100) (range 100)))
          e (js/kr.retire_begin_read)
          k0 (cg (cnt) 6)]
      (dotimes [i 1000] (swap! a assoc :k i))
      (js/kr.retire_end_read e)
      (let [slots (- (cg (cnt) 6) k0)]
        (is (pos? slots) "the write path computes min_safe at all")
        (is (<= slots 2000)
            "the scan stops at the first pinned slot every time: at most 2 per write")))))
