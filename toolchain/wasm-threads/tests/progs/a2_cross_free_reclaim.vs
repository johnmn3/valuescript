(ns a2-cross-free-reclaim
  "L03 C4 (mesh half): future 0 (worker 1) fills one class-4 page and
   returns its offsets; future 1 (worker 2) frees them all (queued on
   the owner's page); future 4 (worker 1 again — future i lands on
   worker i mod 4) re-allocates the same count and must get every one
   back from the drain, claiming no new region. Main prints
   region-delta over the whole run and reclaimed= k/n."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [r0 (js/kr.region_ctr)
      fill (thread-join
             (thread-future
               (fn []
                 (let [one  (js/kr.alloc_blocks 4 1)
                       info (js/kr.alloc_page_info (first one))
                       more (js/kr.alloc_blocks 4 (- (nth info 4) 1))]
                   (into one more)))))
      n    (count fill)]
  (if (vector? fill)
    (do
      (thread-join (thread-future (fn [] (js/kr.free_blocks fill) n)))
      (thread-join (thread-future (fn [] 0)))
      (thread-join (thread-future (fn [] 0)))
      (let [back (thread-join
                   (thread-future (fn [] (js/kr.alloc_blocks 4 n))))]
        (if (vector? back)
          (println "region-delta=" (- (js/kr.region_ctr) r0)
                   "reclaimed=" (count (filter (set fill) back)) "/" n)
          (println "region-delta= DUMMY reclaimed= DUMMY"))))
    (println "region-delta= DUMMY reclaimed= DUMMY")))
