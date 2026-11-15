(ns deref-timeout
  "L13 C3 (mesh): `(deref f ms timeout-val)` answers the timeout value once ms elapse. A 500 ms body on a worker,
   a 10 ms timeout. Expected: deref= [:timeout true] (the timeout bounds the wait: elapsed under 300 ms)."
  (:require [vs.thread]))
(let [t0 (System/currentTimeMillis)
      v (deref (future (Thread/sleep 500) :done) 10 :timeout)
      el (- (System/currentTimeMillis) t0)]
  (println "deref=" (pr-str [v (< el 300)])))
