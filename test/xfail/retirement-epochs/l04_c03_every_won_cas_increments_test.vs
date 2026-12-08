;; gaps: RE-2 RE-8 · constraints: L04/C3
;; vs-test-timeout: 120
(ns l04-c03-every-won-cas-increments-test
  "L04 C3 -- FAILS TODAY (R2: [0 0 ...]; R12: re_m4a 1 passed 1 failed).

   Gap: RE-2, RE-8. VSv1: incrementEpoch inside the won-CAS branch only
   (core.js:3885-3894), answering the NEW epoch (epoch.js:144-146);
   docs/epoch-gc/README.md:88 invariant 7. First-round RE-M4a/RE-M4b are honest
   tests of this and are kept (re_m4a_*, re_m4b_*)."
  (:require [clojure.test :refer [deftest is testing]]))

;; In a linked program every `is` is itself two won CASes on the test driver's own result atoms
;; (vs1_clojure_test.vs report-pass!: two reset!s), each advancing the epoch. So the epoch reads below bracket the
;; write under test with nothing between them -- no `is`, no other atom write -- and every assertion comes after the
;; last read.
(deftest a-won-compare-and-set-increments-exactly-once
  (testing "a won compare-and-set! advances the epoch exactly once"
    (let [a (atom {:x 1})
          c0 (js/kr.retire_epoch_current)
          won (compare-and-set! a {:x 1} {:x 2})
          c1 (js/kr.retire_epoch_current)]
      (is (true? won) "the CAS wins")
      (is (= (+ c0 1) c1)
          "exactly one increment per won CAS"))))

(deftest reset-and-an-unknown-swap-fn-increment-exactly-once
  (testing "reset! and an unknown swap fn each advance the epoch exactly once"
    (let [a (atom {:x 1})
          c0 (js/kr.retire_epoch_current)
          _ (reset! a {:y 2})
          c1 (js/kr.retire_epoch_current)
          _ (swap! a (fn [m] (assoc m :u 1)))
          c2 (js/kr.retire_epoch_current)]
      (is (= (+ c0 1) c1) "reset! increments once")
      (is (= {:y 2 :u 1} @a) "the unknown swap fn applied")
      (is (= (+ c0 2) c2)
          "an unknown swap fn increments exactly once"))))
