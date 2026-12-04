(ns c4-same-thread
  "C4 control: the transient is created AND mutated on the SAME worker
   (future 0 -> worker 0 creates; future 2 -> worker 0 mutates; future 1 is a
   pad on worker 1 to shift the deterministic assignment). The owner guard
   must NOT fire here: same-worker mutation is legal and must succeed
   (same-count= 4). If this control fails, the cross-thread outcome cannot be
   attributed to the guard. Replay-safe via (transient? t2) (see
   c4_cross_thread.vs)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [t (thread-join (thread-future (fn [] (transient [1 2 3]))))
      _pad (thread-join (thread-future (fn [] :pad)))
      t2 (thread-join (thread-future (fn [] (conj! t 4))))]
  (if (transient? t2)
    (println "same-count=" (count (persistent! t2)))
    (println "same-count= DUMMY")))
