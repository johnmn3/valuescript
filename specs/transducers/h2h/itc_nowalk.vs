(ns ^{:vs/auto-walk false} museum.iterate-chain)
;; c20 lazy-chain fusion: iterate an LCG, map, filter, take n, reduce: a chain over an infinite source that never
;; needs its intermediate seqs.
;; args: <n>

(defn run [n]
  (->> (iterate #(mod (+ (* % 1103515245) 12345) 2147483648) 1)
       (map #(quot % 65536))
       (filter even?)
       (take n)
       (reduce + 0)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
