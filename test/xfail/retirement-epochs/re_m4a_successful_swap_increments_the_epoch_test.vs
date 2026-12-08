;; gaps: RE-M4 · constraints: L04
;; vs-test-timeout: 120
(ns re-m4a-successful-swap-increments-the-epoch-test
  "RE-M4a successful-swap-increments-the-epoch — FAILS TODAY.

   Gap: RE-M4, epoch increment on successful swap. VSv1: every won CAS did
   incrementEpoch and answered the NEW epoch (epoch.js:144-146); the retire stamp
   used that answer (core.js:3892-3894), and readers pinning after the increment
   were protected at the new epoch. VSv2 today: retire_epoch_inc is exported
   (retire.vs:1159) and unit-tested (parity pin-and-unpin), but no runtime write
   path calls it — the epoch never advances in a linked program, so even a
   restored sweeper could never observe an epoch boundary.

   Expected: c1 == c0 + 1. Actual today: c0 (nothing increments it)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest successful-swap-increments-the-epoch
  (testing "a won swap advances the epoch exactly once"
    ;; Both epoch reads bracket the swap with nothing between them: in a linked program every `is` is itself
    ;; two won CASes on the test driver's own result atoms (vs1_clojure_test.vs report-pass!), so a read taken
    ;; after an `is` has counted the driver's writes, not the swap's.
    (let [atm (atom {:x 1})
          c0 (js/kr.retire_epoch_current)
          _ (swap! atm assoc :k 1)
          c1 (js/kr.retire_epoch_current)]
      (is (= {:x 1 :k 1} @atm) "the swap itself worked")
      (is (= (+ c0 1) c1)
          "exactly one increment per won CAS (VSv1 incrementEpoch on CAS success)"))))
