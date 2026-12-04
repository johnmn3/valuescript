(ns museum.partition-window)
;; c07 injest parfusable (stateful steps): map, partition-all, map over each window, filter, then a max and a
;; count from the same seq; partition-by splits runs.
;; args: <n>

(defn run [n]
  (let [sums (->> (range n)
                  (map #(mod (* % 7919) 1009))
                  (partition-all 16)
                  (map #(reduce + %))
                  (filter odd?))
        runs (->> (range n)
                  (map #(quot (mod (* % 31) 97) 10))
                  (partition-by even?)
                  (map count))]
    [(reduce max 0 sums) (count sums) (reduce max 0 runs) (count runs)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
