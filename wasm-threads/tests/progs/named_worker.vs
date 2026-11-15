(ns named-worker
  "L13 C14 (mesh): `(spawn {:id :w1})` answers a worker handle; `in` routes to a fixed worker, so two `(in h ...)`
   calls report the same WORKER id (a worker id is >= 1; main is 0). Expected: same= true. Needs L05's per-worker
   mailbox protocol: the mesh today assigns a worker by a global round-robin counter (transform.py $vs_thread_spawn),
   so two dispatches land on different workers. `@(future 1)` reaches vs.thread/thread-future, which transform.py
   needs to find the invoke dispatcher (a program that never reaches it fails `could not find invoke dispatcher`)."
  (:require [vs.thread :refer [worker-id]]))
(when (zero? (worker-id))
  @(future 1)
  (let [h (spawn {:id :w1})
        a @(in h (worker-id))
        b @(in h (worker-id))]
    (println "same=" (and (= a b) (pos? a)) "ids=" a b)))
