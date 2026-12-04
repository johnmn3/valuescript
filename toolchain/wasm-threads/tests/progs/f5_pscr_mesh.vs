(ns f5-pscr-mesh
  "U2.2 F5-MESH (L-PSCR, the wave-3 mesh leg): 4 workers x 50 tasks = 200 tasks.
   Every task computes its payload through a nested future (@(future @(future
   ...))), then -- with no yield while the frame is open -- opens a
   vs.ThreadUnsafePscr table on its own thread, stages field values, adds two
   keys through the fused add! row (the second add of the task key is a hit:
   the header's checked-+ combiner applies), reads the combined fields back
   through reserve!/staged/commit!, promotes the table to a persistent map,
   and closes. Each task answers its own thread's claimed-region count from
   stats: a worker claims its run once and reuses it across all its tasks
   (close! restores TOP), so after 200 tasks every answer is still 1 --
   claimed regions flat. A task answers -1 when open! fails and -2 when any
   readback disagrees. Expected: tasks= 200 maxregions= 1 bad= 0"
  (:require [vs.thread]))

(defn one-task [i]
  (let [base @(future @(future (+ i 100)))
        t (vs.ThreadUnsafePscr/open! 2 0 0 257 0)]
    (if (zero? t)
      -1
      (do (vs.ThreadUnsafePscr/stage! t 0 base)
          (vs.ThreadUnsafePscr/stage! t 1 1)
          (vs.ThreadUnsafePscr/add! t (str "k" i))
          (vs.ThreadUnsafePscr/stage! t 0 5)
          (vs.ThreadUnsafePscr/stage! t 1 2)
          (vs.ThreadUnsafePscr/add! t (str "k" i))
          (vs.ThreadUnsafePscr/stage! t 0 1)
          (vs.ThreadUnsafePscr/stage! t 1 1)
          (vs.ThreadUnsafePscr/add! t "shared")
          (let [r (vs.ThreadUnsafePscr/reserve! t (str "k" i))
                ok (and (= 1 r)
                        (= (+ base 5) (vs.ThreadUnsafePscr/staged t 0))
                        (= 3 (vs.ThreadUnsafePscr/staged t 1)))]
            (vs.ThreadUnsafePscr/commit! t)
            (let [m (vs.ThreadUnsafePscr/to-persistent! t)
                  ok2 (= 2 (count m))]
              (vs.ThreadUnsafePscr/close! t)
              (if (and ok ok2)
                (first (vs.ThreadUnsafePscr/stats))
                -2)))))))

(let [fs (mapv (fn [i] (future (one-task i))) (range 200))
      rs (mapv deref fs)]
  (println "tasks=" (count rs)
           "maxregions=" (reduce max rs)
           "bad=" (count (filter neg? rs))))
