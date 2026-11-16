;; diagnostic probe (perf re-baseline 2026-10, not a benchmark): box_small.vs's loop (every counter below 4,096) with one
;; aget and one aset of a small value per iteration — nqueen's array traffic without its large values. Prints n.
(let [n (if (seq *command-line-args*) (parse-long (first *command-line-args*)) 1000000)
      outer (quot n 1000)
      a (make-array 1)]
  (aset a 0 7)
  (println (loop [j 0 acc 0]
             (if (< j outer)
               (recur (inc j) (loop [i 0] (if (< i 1000) (do (aset a 0 (aget a 0)) (recur (inc i))) i)))
               (* j acc)))))
