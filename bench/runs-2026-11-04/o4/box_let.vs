;; O4 control (vs-eve-ops, 2026-11-04): the same fresh box per iteration as arr_big, held in a loop local instead of
;; an array slot. Run: box_let.wasm <n>.
(let [n (if (seq *command-line-args*) (parse-long (first *command-line-args*)) 1000000)]
  (println (loop [i 0 v 5000] (if (< i n) (recur (inc i) (+ 5000 i)) v))))
