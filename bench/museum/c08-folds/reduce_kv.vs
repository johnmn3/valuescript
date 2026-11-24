(ns museum.reduce-kv)
;; c08 folds: reduce-kv over a map built with zipmap: invert it, sum keys by value bucket, and count matches.
;; args: <n>

(defn run [n]
  (let [m (zipmap (range n) (map #(mod (* % 31) 1013) (range n)))
        inverted (reduce-kv (fn [acc k v] (update acc v (fnil conj []) k)) {} m)
        buckets (reduce-kv (fn [acc k v] (update acc (mod v 10) (fnil + 0) k)) (sorted-map) m)
        evens (reduce-kv (fn [c k v] (if (even? (+ k v)) (inc c) c)) 0 m)]
    [(count inverted) (count (get inverted 7)) buckets evens]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
