(ns n3-empty-init
  "N3: empty-init cliff probe. If _start matches neither the try_table
   extractor (>=10 global.sets, i32 local 0) nor the legacy literal pattern
   (>=10 contiguous literal seqs), vs_worker_init flips init_active and does
   NOTHING: workers enter the loop with uninitialized globals (only raw data
   segment bytes), silently computing wrong results while main is correct.
   This minimal program checks whether the cliff triggers: the worker's view
   of the top-level def must equal main's."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def greeting "hello")
(let [f (thread-future (fn [] greeting))]
  (println "worker-greeting=" (thread-join f))
  (println "main-greeting=" greeting))
