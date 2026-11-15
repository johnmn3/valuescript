(ns future-dispatch-latency
  "L13 (mesh; carries the retired vs/test/vs/p2_future_dispatch_latency_test.vs): the `future` call itself is
   dispatch-only: it returns before a 500 ms body completes. VSv1: runtime.js `thread-future` :5732-5777 answers a
   pending VFuture. Expected: dispatch= [true :done]."
  (:require [vs.thread]))
(let [t0 (System/currentTimeMillis)
      f (future (Thread/sleep 500) :done)
      el (- (System/currentTimeMillis) t0)]
  (println "dispatch=" (pr-str [(< el 100) @f])))
