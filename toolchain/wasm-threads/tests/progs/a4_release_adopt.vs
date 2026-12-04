(ns a4-release-adopt
  "L03 C16 + C18 race half (+ C19's static half lives in run.py).
   Phase 1: future 0 (worker 1) allocates one class-4 block and calls
   alloc_release_pages, orphaning its page; future 1 (worker 2)
   allocates one class-4 block — it must adopt the orphan (its owner
   becomes allocator id 3: worker id 2 + 1) with no new region.
   Phase 2: future 4 (worker 1) fills 4 class-4 pages and releases
   them; futures 8-11 (workers 1-4) then allocate 5,000 class-4 blocks
   each, at once; all 20,000 offsets must be distinct."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- fill-pages [cls pages]
  (loop [acc [] seen #{}]
    (if (>= (count seen) pages)
      acc
      (let [b (js/kr.alloc_blocks cls 256)]
        (recur (into acc b)
               (into seen (map #(nth (js/kr.alloc_page_info %) 0) b)))))))
(let [r0 (js/kr.region_ctr)
      o1 (thread-join (thread-future (fn [] (let [b (js/kr.alloc_blocks 4 1)]
                                              (js/kr.alloc_release_pages)
                                              (first b)))))]
  (if (number? o1)
    (do
      (let [o2 (thread-join (thread-future (fn [] (first (js/kr.alloc_blocks 4 1)))))]
        (when (number? o2)
          (println "adopted-owner=" (nth (js/kr.alloc_page_info o2) 1)
                   "region-delta=" (- (js/kr.region_ctr) r0))))
      (thread-join (thread-future (fn [] 0)))
      (thread-join (thread-future (fn [] 0)))
      (thread-join (thread-future (fn [] (fill-pages 4 4) (js/kr.alloc_release_pages) 0)))
      (thread-join (thread-future (fn [] 0)))
      (thread-join (thread-future (fn [] 0)))
      (thread-join (thread-future (fn [] 0)))
      (let [parts (mapv thread-join
                        (mapv (fn [_] (thread-future (fn [] (js/kr.alloc_blocks 4 5000))))
                              (range 4)))]
        (if (every? vector? parts)
          (let [all (into [] (apply concat parts))]
            (println "distinct=" (count (distinct all)) "total=" (count all)))
          (println "distinct= DUMMY total= DUMMY"))))
    (println "adopted-owner= DUMMY region-delta= DUMMY")))
