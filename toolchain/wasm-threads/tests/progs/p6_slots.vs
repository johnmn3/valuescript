(ns p6-slots
  "P6b: slot exhaustion. Spawn 800 futures with NO join until all are
   spawned, then join all. SLOTS_PER_WORKER=64 and future i -> worker i%N,
   slot (i/N)%64: the 65th in-flight future for a worker makes
   vs_thread_spawn block in wait32 until a join frees its slot -- but the
   spawning thread is the one that must join, so spawn throughput collapses
   into a deadlock. 800 futures exceed 64 in-flight per worker for any N<=12.
   Must complete; today it hangs."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [futs (mapv (fn [i] (thread-future (fn [] i))) (range 800))]
  (println "spawned=" (count futs))
  (let [results (mapv thread-join futs)]
    (println "joined=" (count results) "checksum=" (reduce + results))))
