(ns a5-region-claims
  "L03 C32: 4 futures each allocate class-14 blocks until their own
   pages-claimed stat (alloc_thread_stats index 1) rises by 8. Main
   prints the region counter's advance and the number of distinct
   pages the four claimed between them: both must be 32 — concurrent
   region claims are distinct and complete."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- claim-8-pages []
  (let [s0 (nth (js/kr.alloc_thread_stats) 1)]
    (loop [acc []]
      (if (>= (- (nth (js/kr.alloc_thread_stats) 1) s0) 8)
        (js/kr.alloc_my_pages 14)
        (recur (into acc (js/kr.alloc_blocks 14 16)))))))
(let [r0    (js/kr.region_ctr)
      parts (mapv thread-join
                  (mapv (fn [_] (thread-future claim-8-pages)) (range 4)))]
  (if (every? vector? parts)
    (println "region-delta=" (- (js/kr.region_ctr) r0)
             "distinct-pages=" (count (distinct (apply concat parts))))
    (println "region-delta= DUMMY distinct-pages= DUMMY")))
