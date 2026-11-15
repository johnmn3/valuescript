(ns wait-any
  "L13 C10 (mesh): `wait-any` answers the first member to settle, by time, not by member order. Members sleep 400 ms
   and 50 ms; the 50 ms member's value comes back in under 300 ms. Expected: waitany= [:fast true]."
  (:require [vs.thread]))
(let [slow (future (Thread/sleep 400) :slow)
      fast (future (Thread/sleep 50) :fast)
      t0 (System/currentTimeMillis)
      r (wait-any (waitable-set [slow fast]))
      el (- (System/currentTimeMillis) t0)]
  (println "waitany=" (pr-str [(nth r 1) (< el 300)])))
