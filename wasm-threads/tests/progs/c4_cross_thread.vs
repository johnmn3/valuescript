(ns c4-cross-thread
  "C4: cross-thread transient mutation must trap via the owner guard. Future 0
   -> worker 0 creates a transient and returns its handle; future 1 -> worker 1
   mutates it with conj!. With the thread-id setters DCE'd (C1-C3) every
   instance keeps id 0, owner stamps are 0, and the guard never fires: the
   mutation silently succeeds (cross-count= 4, rc 0). When the guard works the
   worker traps and main hangs in join (timeout).
   NOTE: the (transient? t2) guard keeps this replay-safe -- during worker
   init replay all joins return the dummy 0, and (persistent! 0) would throw
   (ClassCastException), killing worker init and deadlocking the host's
   init_done barrier. The guard skips verification on the dummy."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [t (thread-join (thread-future (fn [] (transient [1 2 3]))))]
  (let [t2 (thread-join (thread-future (fn [] (conj! t 4))))]
    (if (transient? t2)
      (println "cross-count=" (count (persistent! t2)))
      (println "cross-count= DUMMY"))))
