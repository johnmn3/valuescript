(ns a11-p5-frees
  "L03 C40 (P5): 4 futures each allocate 200,000 class-4 blocks
   (untimed), then time freeing them all — owner-local frees are a
   plain bit clear plus a free-list push, so the 4-worker per-free
   cost must stay within 2.0x of the single worker's. Each future
   times its own free; main prints the mean."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- timed-free []
  (let [v  (js/kr.alloc_blocks 4 200000)
        t0 (System/nanoTime)
        _  (js/kr.free_blocks v)
        t1 (System/nanoTime)]
    (/ (- t1 t0) 1000000.0)))
(let [parts (mapv thread-join
                  (mapv (fn [_] (thread-future timed-free)) (range 4)))]
  (if (every? number? parts)
    (println "free-ms=" (/ (reduce + parts) (count parts)))
    (println "free-ms= DUMMY")))
