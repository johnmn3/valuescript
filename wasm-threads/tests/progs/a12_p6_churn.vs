(ns a12-p6-churn
  "L03 C41 (P6): 8 cycles; cycle c spawns exactly one future, so it
   lands on worker (c mod 4)+1. The future allocates 50,000 class-4
   blocks, FREES ALL OF THEM, then calls alloc_release_pages --
   orphaning pages whose blocks are free, for the next worker to adopt
   before it claims anything (design 4.3 step 6; VSv1 _tryAdoptOrphan
   runs before pool.create). Main records the region counter after each
   cycle and prints the per-cycle deltas: the live set is empty at every
   release, so only the first cycle may claim (d1..d7 must all be 0).
   (A cycle that kept its 50,000 blocks live could not satisfy this: 50,000
   x 64 B = 3,200,000 B of new live payload per cycle exceeds three 1 MB
   regions, so each such cycle must claim regions.)"
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- cycle []
  (let [v (js/kr.alloc_blocks 4 50000)]
    (js/kr.free_blocks v)
    (js/kr.alloc_release_pages)))
(let [marks (loop [c 0 acc [(js/kr.region_ctr)]]
              (if (>= c 8)
                acc
                (do (thread-join (thread-future cycle))
                    (recur (inc c) (conj acc (js/kr.region_ctr))))))
      deltas (mapv - (rest marks) marks)]
  (println "deltas=" deltas))
