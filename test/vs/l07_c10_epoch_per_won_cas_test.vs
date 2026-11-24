(ns l07-c10-epoch-per-won-cas-test
  "L07 C10 -- a won CAS increments the retire epoch exactly once and a lost attempt not at all: after
   (swap! a assoc :k 1) the epoch is c0 + 1; after the forcing shape (one inner reset! win, one lost attempt, one
   swap! win) it is c1 + 2.

   VSv1 core.js:3985-3986@1b37d45e (\"5a. Increment global epoch\" on CAS success only; eve/epoch.js:144-146
   incrementEpoch). L04 owns the epoch model; this work's CAS (kcas) calls the increment. Cross-check, L04's file:
   vs/test-xfail/retirement-epochs/re_m4a_successful_swap_increments_the_epoch_test.vs.
   Both epoch reads bracket the write with nothing between them: in a linked program every `is` is itself two won
   CASes on the test driver's own result atoms, so a read taken after an `is` has counted the driver's writes.
   Plan: the L07 plan C10 (gap ATOM-01, the epoch hand-off)."
  (:require [clojure.test :refer [deftest testing is]]))

;; THE WARM-UP (stream 7, 2026-11-23): a program's FIRST reset! makes its write lambda's var-table row
;; (core.vs prog-h-state-aset-fn: rt-var-put-absent!), a registry write — itself a won CAS that advances the epoch. MEASURED on
;; CP17 (pair 9556c54e, specs/fold-fix/probes/s7/epoch2.vs): the first reset! of a program +2, the second +1, the forcing shape below
;; +2 once warm; inside the bracket it read c1 + 3 (expected: 1044, actual: 1045). One reset! of a scratch atom before c0 keeps
;; that one-time write out of the bracket, so the bracket holds exactly the writes it names.
(def warm (atom nil))
(deftest a-won-cas-increments-the-epoch-once-a-lost-attempt-not-at-all
  (reset! warm 0)
  (let [a (atom {:x 1})
        c0 (js/kr.retire_epoch_current)
        _ (swap! a assoc :k 1)
        c1 (js/kr.retire_epoch_current)
        ;; the first attempt (old holds :k) resets the atom, so its CAS loses; the retry (old = {:z 9}) just answers
        _ (swap! a (fn [old]
                     (if (contains? old :k)
                       (do (reset! a {:z 9}) (assoc old :w 1))
                       (assoc old :w 1))))
        c2 (js/kr.retire_epoch_current)]
    (is (= {:z 9 :w 1} @a) "the retry's win")
    (is (= (+ c0 1) c1) "a won swap! advances the epoch exactly once")
    (is (= (+ c1 2) c2) "one reset! win + one swap! win; the lost attempt adds nothing")))
