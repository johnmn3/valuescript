(ns museum.iterate-chain-xd)
;; step 2 arm B: iterate_chain computation spelled as one transduce.
;; args: <n>

(defn run [n]
  (transduce (comp (map #(quot % 65536))
                   (filter even?)
                   (take n))
             + 0 (iterate #(mod (+ (* % 1103515245) 12345) 2147483648) 1)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
