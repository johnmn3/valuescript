(ns a1-distinct-offsets
  "L03 C3: 4 futures x 40,000 live alloc_block(4) must receive 160,000
   distinct offsets — with the hosts' allocator ids set, and again with
   --no-alloc-id (the unset condition takes the shared atomic path).
   Replay-safe: worker-init replays join as the dummy 0, so real numbers
   print only when every join answered a vector; the harness reads the
   LAST distinct= line (main's real run)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [futs  (mapv (fn [_] (thread-future (fn [] (js/kr.alloc_blocks 4 40000)))) (range 4))
      parts (mapv thread-join futs)]
  (if (every? vector? parts)
    (let [all (into [] (apply concat parts))]
      (println "distinct=" (count (distinct all)) "total=" (count all)))
    (println "distinct= DUMMY total= DUMMY")))
