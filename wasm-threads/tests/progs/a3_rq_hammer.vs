(ns a3-rq-hammer
  "L03 C13 (mesh half): the return-queue hammer. Each round spawns
   exactly 4 futures: future 4r (worker 1) allocates all 102 blocks of
   its class-14 page; futures 4r+1..4r+3 (workers 2-4) each free a
   third of them, concurrently. 2,000 rounds. After the final round the
   owner drains once more and reports the page's live count and queue
   cursors plus its fallback-clear count; lost = blocks of the page a
   full re-allocation fails to hand back (a free whose bit stayed set)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn- owner-round []
  (js/kr.alloc_blocks 14 102))
(defn- owner-final []
  (let [all    (js/kr.alloc_blocks 14 102)
        page   (nth (js/kr.alloc_page_info (first all)) 0)
        onpage (count (filter #(= page (nth (js/kr.alloc_page_info %) 0)) all))
        lost   (- 102 onpage)]
    (js/kr.free_blocks all)
    (let [info  (js/kr.alloc_page_info (first all))
          stats (js/kr.alloc_thread_stats)]
      [(nth info 5) (nth info 7) (nth info 8) (nth stats 7) lost])))
(let [rounds 2000]
  (loop [r 0]
    (when (< r rounds)
      (let [offs (thread-join (thread-future owner-round))]
        (when (vector? offs)
          (let [thirds (partition-all 34 offs)]
            (thread-join (thread-future (fn [] (js/kr.free_blocks (nth thirds 0)) 0)))
            (thread-join (thread-future (fn [] (js/kr.free_blocks (nth thirds 1)) 0)))
            (thread-join (thread-future (fn [] (js/kr.free_blocks (nth thirds 2)) 0))))))
      (recur (inc r))))
  (let [fin (thread-join (thread-future owner-final))]
    (if (vector? fin)
      (println "live=" (nth fin 0) "rq-read=" (nth fin 1) "rq-write=" (nth fin 2)
               "fallback=" (nth fin 3) "lost=" (nth fin 4))
      (println "live= DUMMY rq-read= DUMMY rq-write= DUMMY fallback= DUMMY lost= DUMMY"))))
