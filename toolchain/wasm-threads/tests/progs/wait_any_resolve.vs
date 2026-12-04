(ns wait-any-resolve
  "L13 C10 (mesh; carries m8's resolve-wakes-a-waiter-parked-in-wait-any): worker A parks in `wait-any` on a bare
   (vfuture); main resolves it with 99 after 100 ms; A answers [vf 99]. VSv1: runtime.js :5864-5975 and
   `_resolveVFutureAt` :110-126. Expected: waitany-resolve= 99. Run with --workers 2."
  (:require [vs.thread :refer [worker-id]]))
(when (zero? (worker-id))
  (let [vf (vfuture)
        a (future (wait-any (waitable-set [vf])))]
    (Thread/sleep 100)
    (vfuture-resolve vf 99)
    (println "waitany-resolve=" (nth @a 1))))
