(ns a10-p4-page-claims
  "L03 C39 (P4): 4 futures each allocate class-14 blocks until their
   instance's pages-claimed stat rises by 64 — the only contended
   operation is the region claim itself (one atomic add; memory.grow
   serializes in the engine, hence the harness's 1.5x threshold, not
   1.0). Each future times its own loop; main prints the mean."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- timed-claim-64 []
  (let [s0 (nth (js/kr.alloc_thread_stats) 1)
        t0 (System/nanoTime)]
    (loop [acc []]
      (if (>= (- (nth (js/kr.alloc_thread_stats) 1) s0) 64)
        (do (count acc) (/ (- (System/nanoTime) t0) 1000000.0))
        (recur (into acc (js/kr.alloc_blocks 14 16)))))))
(let [parts (mapv thread-join
                  (mapv (fn [_] (thread-future timed-claim-64)) (range 4)))]
  (if (every? number? parts)
    (println "claim-ms=" (/ (reduce + parts) (count parts)))
    (println "claim-ms= DUMMY")))
