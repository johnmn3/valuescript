(ns a6-shared-first-region
  "L03 C33 (mesh half): 4 workers each allocate one class-6 block. The
   first claim mints a 1 MB region as 16 sub-pages of 64 KB — one owned
   by the claimer, 15 ORPHAN — and the other three workers adopt
   siblings instead of claiming: region-delta must be 1."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [r0    (js/kr.region_ctr)
      parts (mapv thread-join
                  (mapv (fn [_] (thread-future (fn [] (js/kr.alloc_blocks 6 1))))
                        (range 4)))]
  (if (every? vector? parts)
    (println "region-delta=" (- (js/kr.region_ctr) r0))
    (println "region-delta= DUMMY")))
