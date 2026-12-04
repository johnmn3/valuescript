;; gaps: P0-D7-stream-std-k · constraints: BUILD 2's cut (program_runtime.vs std_kind, a cut-leg port module, b2419818bc) — that landing moves this file into vs/test/ (check-suite-hygiene C1)
(ns stream-std-kind-test
  "D7 (model-migration scope §7): prog:vs.core/rt-stream-std (program_runtime.vs f1332) wrote a stream into box-table
   +32832 + 4k for ANY k — k = 3 the LONG literal cache's table pointer (+32844), k = 0 the foreign thread's binding base
   (+32832, rt-thread-base), k = 5 the word past the 32,852-byte table. The standard streams have three seats: 1 *out*,
   2 *err*, 4 *in*.

   RED on the shipped pair 84f500c18547ac32 (MEASURED 2026-10-30 3:49-3:50 PM ET, the lane's STATUS receipt 1): k = 3
   asked first answered a stream of kind 3; k = 0 moved rt-thread-base from 0 to 39980608. On the port module itself
   (vs/test-xfail/phase0-guards/prog_guards.py, 5:22 PM ET): base RED 3/3, fixed GREEN 0/3. GREEN once a cut carries
   $std_kind (IllegalArgumentException \"No standard stream of kind: <k>\")."
  (:require [clojure.test :refer [deftest is]]))

(deftest only-the-three-standard-streams-have-seats
  (is (thrown-with-msg? IllegalArgumentException #"No standard stream of kind: 3" (vs.core/rt-stream-std 3)))
  (is (thrown-with-msg? IllegalArgumentException #"No standard stream of kind: 0" (vs.core/rt-stream-std 0)))
  (is (thrown-with-msg? IllegalArgumentException #"No standard stream of kind: 5" (vs.core/rt-stream-std 5)))
  (is (= 0 (vs.core/rt-thread-base)) "the foreign thread's binding base is untouched")
  (is (identical? (vs.core/rt-stream-std 1) (vs.core/rt-stream-std 1)) "*out*'s seat still answers its one stream"))
