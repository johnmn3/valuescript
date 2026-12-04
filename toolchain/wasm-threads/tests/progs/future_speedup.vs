(ns future-speedup
  "L13 (mesh; carries the retired vs/test/vs/p1_future_parallel_speedup_test.vs): 8 futures of 250 ms each finish in
   well under the 2000 ms serial sum. Prints the wall time of the 8 derefs: wall-ms= <n>; the harness bounds it at
   0.75 x the serial sum with --workers 4."
  (:require [vs.thread]))
(let [t0 (System/currentTimeMillis)
      fs (mapv (fn [_] (future (Thread/sleep 250) :ok)) (range 8))
      vs (mapv deref fs)
      el (- (System/currentTimeMillis) t0)]
  (println "wall-ms=" el "n=" (count vs)))
