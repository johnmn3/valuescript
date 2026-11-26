(ns museum.iterate-chain-seq)
;; step 2 arm C: iterate_chain computation spelled as sequence view + reduce.
;; args: <n>

(defn run [n]
  (reduce + 0 (sequence (comp (map #(quot % 65536))
                              (filter even?)
                              (take n))
                        (iterate #(mod (+ (* % 1103515245) 12345) 2147483648) 1))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
