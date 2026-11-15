(ns l07-c4-swap-win-allocation-test
  "L07 C4 -- a `swap!` win allocates no block that a `reset!` of the same value does not: over 1,000 statement swaps
   of an unknown fn the live-block census grows by no more than 1,000 `reset!`s of (f @a) plus 10; the same for a
   known fn (the commit-loop path) against the equivalent reset!.

   The re-check's missed item 4: a swap! that
   allocates an [old nv] vector on every win and a closure per call. VSv1 allocated one {:val} wrapper per attempt
   and nothing else (core.js:3968). Measurement: js/kr.alloc_class_audit (vs/test/vs/retire_oracle_rows_test.vs:7-14
   documents the 32 numbers) summed over classes 0-14; threshold swap-delta <= reset-delta + 10.
   MEASURED 2026-10-13 on the committed builder (chain10, the loops with a per-call closure and a per-win [old nv]
   vector): the plan's B1 program answers [2010 4013 8013] -- 1,000 reset!s of (f @a) grow the live-block census by
   4,013 blocks, 1,000 statement swap!s of the same f by 8,013 -- so this file is red there and lives in
   test-xfail/ until the fixed builder passes it. (The plan's B1 baseline, [2010 2095 1066], was taken on the
   pre-CAS builder.)
   Plan: the L07 plan C4 (gap ATOM-01, the re-check's residue 4)."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- live [] (reduce + (subvec (js/kr.alloc_class_audit) 0 15)))

(deftest a-swap-win-allocates-no-more-than-a-reset
  (testing "an unknown fn (the swap loop's path)"
    (let [a (atom 0)
          f (fn [v] (inc v))]
      (dotimes [i 10] (swap! a f))
      (let [b0 (live)
            _ (dotimes [i 1000] (reset! a (f @a)))
            b1 (live)
            _ (dotimes [i 1000] (swap! a f))
            b2 (live)
            reset-delta (- b1 b0)
            swap-delta (- b2 b1)]
        (is (<= swap-delta (+ reset-delta 10))
            (str "swap-delta " swap-delta " vs reset-delta " reset-delta)))))
  (testing "a known fn (the commit loop's path)"
    (let [a (atom (zipmap (range 300) (range 300)))]
      (dotimes [i 10] (swap! a assoc (mod i 300) i))
      (let [b0 (live)
            _ (dotimes [i 1000] (reset! a (assoc @a (mod i 300) i)))
            b1 (live)
            _ (dotimes [i 1000] (swap! a assoc (mod i 300) i))
            b2 (live)
            reset-delta (- b1 b0)
            swap-delta (- b2 b1)]
        (is (<= swap-delta (+ reset-delta 10))
            (str "swap-delta " swap-delta " vs reset-delta " reset-delta))))))
