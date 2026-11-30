(ns museum.map-filter-sum-seq)
;; step 2 arm C: map_filter_sum computation spelled as sequence view + reduce.
;; args: <n>

(defn run [n]
  (reduce + 0 (sequence (comp (map #(* % %))
                              (filter even?)
                              (map #(mod % 1000003)))
                        (range n))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
