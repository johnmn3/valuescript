(ns a13-p8-class15
  "L03 C42 (P8): 4 futures each build 5,000 strings of 20,480 chars —
   one class-15 allocation each, kept live in a vector — and time the
   loop. Owned class-15 pages are claimed without the shared lock, so
   the 4-worker per-alloc cost must stay within 2.0x of serial. Each
   future times its own loop; main prints the mean."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- timed-build []
  (let [t0 (System/nanoTime)
        v  (mapv (fn [_] (apply str (repeat 20480 "x"))) (range 5000))
        t1 (System/nanoTime)]
    (count v)
    (/ (- t1 t0) 1000000.0)))
(let [parts (mapv thread-join
                  (mapv (fn [_] (thread-future timed-build)) (range 4)))]
  (if (every? number? parts)
    (println "c15-ms=" (/ (reduce + parts) (count parts)))
    (println "c15-ms= DUMMY")))
