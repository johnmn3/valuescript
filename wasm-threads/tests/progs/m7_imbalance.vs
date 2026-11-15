(ns m7-imbalance
  "M7: no work-stealing. 8 futures on 4 workers (future i -> worker i%4):
   futures 0 and 4 are slow (2s each) and both land on worker 0 (slots 0,1),
   whose loop drains slots in fixed order; the rest are fast. Workers 1-3 go
   idle after their fast futures while worker 0 grinds 2s+2s sequentially.
   Total wall must be ~=2s iff idle workers can steal; today it is ~=4s.
   (Joins run in spawn order: out-of-order join would deadlock on the slot-
   free handshake, a separate protocol property.)"
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [t0 (System/currentTimeMillis)
      futs (mapv (fn [i]
                   (thread-future
                    (fn [] (if (or (= i 0) (= i 4))
                            (do (Thread/sleep 2000) :slow)
                            :fast))))
                 (range 8))
      results (mapv thread-join futs)
      dt (- (System/currentTimeMillis) t0)]
  (println "total-ms=" dt "n=" (count results)))
