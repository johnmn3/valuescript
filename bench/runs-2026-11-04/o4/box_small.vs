;; diagnostic probe (perf re-baseline 2026-10, not a benchmark): the same n iterations as box_big.vs (n a multiple of
;; 1,000, n / 1,000 < 4,096), as 1,000-step inner loops inside an outer loop, so every counter value stays below 4,096
;; (the runtime's small-int box table) and no `inc` needs a new box. Run: box_small.wasm <n>. Prints n.
(let [n (if (seq *command-line-args*) (parse-long (first *command-line-args*)) 1000000)
      outer (quot n 1000)]
  (println (loop [j 0 acc 0]
             (if (< j outer)
               (recur (inc j) (loop [i 0] (if (< i 1000) (recur (inc i)) i)))
               (* j acc)))))
