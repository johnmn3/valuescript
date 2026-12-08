;; gaps: RE-2 · constraints: L04/C7
;; vs-test-timeout: 180
(ns l04-c07-no-free-under-a-reader-at-the-current-epoch-test
  "L04 C7 -- FAILS TODAY (R4: the counters row does not exist; R7 is vacuous).

   Gap: RE-2. VSv1 core.js:3774-3793 (entry.epoch < minSafe - 2 is the ONLY free
   condition -- no immediate-free path on a committed write), epoch.js:290-323
   (retiredEpoch >= minSafe stays). The audit's new_defects[5]: the ms == cur fast
   path frees under a reader pinned at cur -- removed, not guarded."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

(deftest a-reader-at-the-current-epoch-defers-an-explicit-retire
  (testing "a pin at cur defers the retire; nothing is freed under it"
    (let [m1 (zipmap (range 100) (range 100))
          m2 (assoc m1 7 :changed)
          c0 (cnt)
          e (js/kr.retire_begin_read)]
      (let [n (cg (js/kr.retire_diff_stats m1 m2) 0)]
        (is (pos? n) "the pair resolves dead nodes")
        (let [c1 (cnt)]
          (is (= [n 0]
                 [(- (cg c1 1) (cg c0 1))
                  (- (cg c1 2) (cg c0 2))])
              "retired +n, freed-now 0 -- the fast path stays removed"))
        (is (= 100 (count m1)) "m1 reads whole while pinned")
        (js/kr.retire_end_read e)))))

(deftest a-reader-at-the-current-epoch-defers-a-swap
  (testing "a pin at cur defers a swap's retire until the margin clears"
    ;; In a linked program every `is` is two won CASes on the test driver's own result atoms (and each of those writes
    ;; retires and sweeps), so the shape runs with NO `is` between its first counter read and its last, and every
    ;; assertion follows it. A statement swap leaves the atom's escape mark where it was (the initial version): the
    ;; warm-up is one, so the swap under test replaces a version that is NOT the mark and retires it. The list is
    ;; drained first so the sweep below frees only what this shape queued.
    (let [a (atom (zipmap (range 100) (range 100)))]
      (swap! a assoc :warm 1)
      (js/kr.retire_epoch_inc)
      (js/kr.retire_epoch_inc)
      (js/kr.retire_epoch_inc)
      (js/kr.retire_sweep)
      (let [c0 (cnt)
            e (js/kr.retire_begin_read)
            _ (swap! a assoc :k :v)
            c1 (cnt)
            _ (js/kr.retire_end_read e)
            _ (js/kr.retire_epoch_inc)
            _ (js/kr.retire_epoch_inc)
            _ (js/kr.retire_sweep)
            c2 (cnt)]
        (is (= 0 (cg c0 0)) "precondition: the retired list was empty before the swap")
        (is (= 0 (- (cg c1 2) (cg c0 2))) "nothing freed under the pin")
        (is (pos? (- (cg c1 1) (cg c0 1))) "the swap retired")
        (is (= (- (cg c2 1) (cg c0 1)) (- (cg c2 3) (cg c0 3)))
            "after unpin and two increments, the sweep frees exactly the retired count")))))
