;; gaps: RE-NF3 · constraints: js-parity §4 S-2
;; vs-test-timeout: 120
(ns re-nf3-double-unpin-does-not-go-negative-test
  "RE-NF3 double-unpin-does-not-go-negative — FAILS TODAY.

   New finding 3 from the test plan (not in the gap doc; js-parity §4 S-2):
   retire_end_read (retire.vs:1187-1192) decrements with no floor — a double unpin
   drives the ring slot to -1, making the next reader at that slot invisible to
   retire_min_safe_epoch (which only treats slots > 0 as pinned). Inherited from
   VSv1's decEpochReaders (epoch.js), but the wasm port must not carry it: a
   second retire_end_read on the same epoch must be a no-op or trap loudly, never
   -1.

   Actual today: readers goes 1 -> 0 -> -1."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest double-unpin-does-not-go-negative
  (testing "an unpaired retire_end_read never drives a ring slot negative"
    (let [e (js/kr.retire_begin_read)]
      (is (= 1 (js/kr.retire_readers e)) "one pin: one reader")
      (js/kr.retire_end_read e)
      (is (= 0 (js/kr.retire_readers e)) "one unpin: no readers")
      (js/kr.retire_end_read e)
      (is (= 0 (js/kr.retire_readers e))
          "a second unpin on the same epoch is a no-op (or traps loudly) — never -1"))))
