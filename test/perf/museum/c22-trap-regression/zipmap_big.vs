(ns museum.zipmap-big)
;; c22 trap regression: zipmap over two ranges. On builder a1e26109 reduce_kv trapped (wasm unreachable) inside
;; program/zipmap at n=500,000 and passed at 50,000. This isolates zipmap alone.
;; args: <n>

(defn run [n]
  (let [m (zipmap (range n) (range n))]
    [(count m) (get m (quot n 2))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
