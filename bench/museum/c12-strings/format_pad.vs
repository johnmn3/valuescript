(ns museum.format-pad)
;; c12 strings: format with width/precision for a report table, then count chars and keep the last row.
;; args: <n>

(defn run [n]
  (let [rows (map #(format "%08d|%-6s|%10.2f|%x" % (str "r" (mod % 1000)) (/ (mod (* % 7919) 100000) 7.0) %) (range n))]
    [(reduce + (map count rows)) (last rows)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
