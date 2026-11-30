(ns museum.minmax-reduce)
;; c09 allocationless literal tuples (SBV probe h_reduce): reduce with a destructured [min max sum] accumulator
;; and an exact-width literal tail, over a vector.
;; args: <n>

(defn run [n]
  (let [v (mapv #(- (mod (* % 7919) 20011) 10000) (range n))]
    (reduce (fn [[mn mx s] x] [(min mn x) (max mx x) (+ s x)]) [Long/MAX_VALUE Long/MIN_VALUE 0] v)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
