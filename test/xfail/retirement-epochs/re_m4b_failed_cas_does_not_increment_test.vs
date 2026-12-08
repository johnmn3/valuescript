;; gaps: RE-M4 · constraints: L04
;; vs-test-timeout: 120
(ns re-m4b-failed-cas-does-not-increment-test
  "RE-M4b failed-cas-does-not-increment — PASSES TODAY (contract guard).

   Gap: RE-M4 conformance. VSv1 incremented only on CAS success — core.js:3885
   guards the increment inside the won-CAS branch. Passes today (nothing increments
   the epoch at all); guards the restored increment against firing on lost races,
   which would prematurely age out other threads' deferred blocks."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest failed-cas-does-not-increment
  (testing "a lost CAS leaves the epoch alone"
    ;; The epoch reads bracket the CAS with nothing between them (an `is` is two won CASes on the driver's own
    ;; result atoms in a linked program -- vs1_clojure_test.vs report-pass! -- and would move the epoch itself).
    (let [atm (atom {:x 1})
          c0 (js/kr.retire_epoch_current)
          won (compare-and-set! atm :wrong-expected :new)
          c1 (js/kr.retire_epoch_current)]
      (is (false? won) "the CAS lost, as set up")
      (is (= {:x 1} @atm) "the failed CAS changed nothing")
      (is (= c0 c1)
          "no increment on a lost race"))))
