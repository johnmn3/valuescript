(ns vfuture-resolve
  "L13 C6 (mesh): a future resolved on another thread wakes its waiter. Worker A waits on a bare (vfuture); worker
   B resolves it with 99 after 100 ms; A answers 99. VSv1: runtime.js `_resolveVFutureAt` :110-126. Expected:
   resolved= 99. Run with --workers 2. The top level runs on main only (a worker's init replay would deref a
   slotless future and throw)."
  (:require [vs.thread :refer [worker-id]]))
(when (zero? (worker-id))
  (let [vf (vfuture)
        a (future @vf)
        b (future (Thread/sleep 100) (vfuture-resolve vf 99))]
    (println "resolved=" @a)))
