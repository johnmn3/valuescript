(ns a7-p1-convoy
  "L03 C36 (P1): 4 futures each allocate 200,000 class-4 blocks and
   time their own loop. Main prints per-worker-ms (the mean of the
   futures' times). The harness runs --workers 1 and --workers 4 and
   asserts the ratio stays <= 2.0 (the pre-work convoy measured 48x at
   the design's worst, 1.78 on the simulated host). With 1 worker the
   four futures serialize on it, so its mean is the serial number."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- timed-alloc []
  (let [t0 (System/nanoTime)
        v  (js/kr.alloc_blocks 4 200000)
        t1 (System/nanoTime)]
    (count v)
    (/ (- t1 t0) 1000000.0)))
(let [parts (mapv thread-join
                  (mapv (fn [_] (thread-future timed-alloc)) (range 4)))]
  (if (every? number? parts)
    (println "per-worker-ms=" (/ (reduce + parts) (count parts)))
    (println "per-worker-ms= DUMMY")))
