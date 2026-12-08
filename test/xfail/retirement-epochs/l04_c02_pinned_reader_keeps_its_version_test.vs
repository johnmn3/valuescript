;; gaps: RE-2 · constraints: L04/C2
;; vs-test-timeout: 180
(ns l04-c02-pinned-reader-keeps-its-version-test
  "L04 C2 -- FAILS TODAY (R3: js/kr.retire_sweep RUN-TRIP; R4: js/kr.retire_counters
   RUN-TRIP; R8 shows the kept half is vacuous today: nothing is ever freed).

   Gap: RE-2. VSv1: beginRead/endRead (epoch.js:194-209), getMinSafeEpoch (:219-232),
   tryFreeRetired frees only when retiredEpoch < minSafe (:290-327), sweepRetiredBlocks
   sets the floor to minSafe (:427-450); the -2 margin: a reader can begin between
   scan and free (core.js:3774-3793). VSv1 tests: test/eve/swap_sweep_test.js:66-117."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

(deftest a-pinned-reader-keeps-the-version-it-holds
  (testing "a version held through a pin survives the writes that retire it"
    (let [a (atom (zipmap (range 100) (range 100)))]
      (swap! a assoc 1000 7)
      (let [v1 (js/kr.atom_peek a)
            c0 (cnt)
            e (js/kr.retire_begin_read)]
        (swap! a assoc 1001 8)
        (is (= [7 101] [(get v1 1000) (count v1)]) "v1 reads intact through the pin")
        (let [c1 (cnt)]
          (is (= 0 (- (cg c1 2) (cg c0 2))) "nothing freed under the pin")
          (is (pos? (- (cg c1 1) (cg c0 1))) "v1's dead nodes were retired"))
        (js/kr.retire_end_read e)
        (js/kr.retire_epoch_inc)
        (js/kr.retire_epoch_inc)
        (let [r1 (- (cg (cnt) 1) (cg c0 1))
              freed (js/kr.retire_sweep)]
          (is (= r1 freed) "the sweep frees exactly the retired count")
          (is (= 0 (cg (cnt) 0)) "the list is empty after the sweep"))))))

;; In a linked program every `is` is two won CASes on the test driver's own result atoms: each advances the epoch, and
;; each such write retires and sweeps. The two epoch-exact shapes below therefore drain the list first (three increments
;; and a sweep), then run with NO `is` between their first epoch operation and their last, and assert afterwards on
;; the values they bound.
(defn- quiesce []
  (js/kr.retire_epoch_inc)
  (js/kr.retire_epoch_inc)
  (js/kr.retire_epoch_inc)
  (js/kr.retire_sweep))

(deftest the-sweep-keeps-a-two-epoch-margin
  (testing "a retired block is freed only two epochs past the sweep's min_safe"
    (let [m1 (zipmap (range 100) (range 100))
          m2 (assoc m1 7 :changed)
          _ (quiesce)
          e (js/kr.retire_begin_read)
          _ (js/kr.retire_epoch_inc)
          n (cg (js/kr.retire_diff_stats m1 m2) 0)
          _ (js/kr.retire_end_read e)
          s1 (js/kr.retire_sweep)
          _ (js/kr.retire_epoch_inc)
          s2 (js/kr.retire_sweep)
          _ (js/kr.retire_epoch_inc)
          s3 (js/kr.retire_sweep)]
      (is (pos? n) "the pair resolves dead nodes")
      (is (= 0 s1) "at cur e+1: the margin holds")
      (is (= 0 s2) "at cur e+2: the margin holds")
      (is (= n s3) "at cur e+3: the margin clears, all n freed"))))

(deftest the-sweep-advances-the-floor
  (testing "a productive sweep writes the floor; the next scan starts there"
    (let [m1 (zipmap (range 50) (range 50))
          m2 (assoc m1 3 :changed)
          _ (quiesce)
          e (js/kr.retire_begin_read)
          _ (js/kr.retire_epoch_inc)
          _ (js/kr.retire_diff_stats m1 m2)
          _ (js/kr.retire_end_read e)
          _ (js/kr.retire_epoch_inc)
          _ (js/kr.retire_epoch_inc)
          _ (js/kr.retire_epoch_inc)
          swept (js/kr.retire_sweep)
          k0 (cg (cnt) 6)
          _ (js/kr.retire_min_safe_epoch)
          k1 (cg (cnt) 6)]
      (is (pos? swept) "the sweep frees (the floor advances to cur)")
      (is (= 1 (- k1 k0))
          "the scan starts at the floor the sweep wrote (= cur) and visits one slot"))))
