;; O4 probe (vs-eve-ops, 2026-11-04): arr_small's shape with a value past the 4,095 box table — every aset stores a
;; FRESH box over the previous one in the same slot. Flat RSS: the overwritten box is let go; RSS linear in n: it is not.
;; Run: arr_big.wasm <n>. Prints the slot's last value.
(let [n (if (seq *command-line-args*) (parse-long (first *command-line-args*)) 1000000)
      a (make-array 1)]
  (aset a 0 5000)
  (println (loop [i 0] (if (< i n) (do (aset a 0 (+ 5000 i)) (recur (inc i))) (aget a 0)))))
