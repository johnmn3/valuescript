;; diagnostic probe (perf re-baseline 2026-10, not a benchmark): n loop iterations whose counter runs 0..n — every
;; value past 4,095 is outside the runtime's small-int box table, so each `inc` past it may allocate a box.
;; Run: box_big.wasm <n>. Prints n.
(let [n (if (seq *command-line-args*) (parse-long (first *command-line-args*)) 1000000)]
  (println (loop [i 0] (if (< i n) (recur (inc i)) i))))
