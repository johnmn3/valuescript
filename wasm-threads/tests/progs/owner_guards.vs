(ns owner-guards
  "L05 C8 (T7): every worker instance carries its own thread ids, so the vec/transient/sarr owner guards are active:
   a transient handed to another worker throws the owner-guard error (cross-thread mutation must not succeed
   silently). c4's shape without the replay guards. Future 1 (worker 1) creates a transient and answers its handle;
   future 2 (worker 2) conj!s it. With real setters the second future throws and the join rethrows: the program ends
   `RUN-TRIP ... throw` and never prints `cross-count`. Without them every instance keeps id 0, the guard never fires
   and `cross-count= 4` prints."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [t (thread-join (thread-future (fn [] (transient [1 2 3]))))
      t2 (thread-join (thread-future (fn [] (conj! t 4))))]
  (println "cross-count=" (count (persistent! t2))))
