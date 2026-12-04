(ns museum.assoc-build)
;; c11 transient-able accumulators: a map built by reduce assoc, a set by reduce conj, and a map rebuilt with
;; dissoc; each accumulator is private to its reduce.
;; args: <n>

(defn run [n]
  (let [m (reduce (fn [m i] (assoc m (mod (* i 7919) n) i)) {} (range n))
        s (reduce conj #{} (map #(mod % 1000) (range n)))
        d (reduce dissoc m (range 0 n 3))]
    [(count m) (get m 1) (count s) (count d)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
