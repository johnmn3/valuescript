(ns cancel-running
  "L13 C4 (mesh; carries c1's `a still-RUNNING future can be cancelled`): Clojure's future-cancel of a running future
   answers true and marks it cancelled. Expected: cancel-running= [true true]. The mesh answers false today:
   $vs_vfuture_cancel accepts only a task-pending (1) or signal-pending (6) slot, and the worker loop ends a task with
   an unconditional state store, so a cancel of a running slot (2) cannot hold -- the worker protocol is L05's."
  (:require [vs.thread :refer [worker-id]]))
(when (zero? (worker-id))
  (let [f (future (Thread/sleep 1000) :late)]
    (Thread/sleep 150)
    (println "cancel-running=" (pr-str [(future-cancel f) (future-cancelled? f)]))))
