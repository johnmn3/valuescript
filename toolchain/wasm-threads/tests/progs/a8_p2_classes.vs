(ns a8-p2-classes
  "L03 C37 (P2): same-class vs distinct-class contention. Phase 1: 4
   futures each allocate 100,000 class-4 blocks. Phase 2: future i
   allocates 100,000 blocks of class 4+i. Each future times its own
   loop and frees its blocks before returning, so phase 2 starts from
   a comparable state. Main prints both means; the harness asserts
   same/distinct <= 1.25: per-thread current pages make the class
   irrelevant to contention."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- timed-alloc-class [cls]
  (let [t0 (System/nanoTime)
        v  (js/kr.alloc_blocks cls 100000)
        t1 (System/nanoTime)]
    (js/kr.free_blocks v)
    (/ (- t1 t0) 1000000.0)))
(let [same (mapv thread-join
                 (mapv (fn [_] (thread-future (fn [] (timed-alloc-class 4))))
                       (range 4)))
      dist (mapv thread-join
                 (mapv (fn [i] (thread-future (fn [] (timed-alloc-class (+ 4 i)))))
                       (range 4)))]
  (if (and (every? number? same) (every? number? dist))
    (println "same-ms=" (/ (reduce + same) 4.0) "distinct-ms=" (/ (reduce + dist) 4.0))
    (println "same-ms= DUMMY distinct-ms= DUMMY")))
