(ns museum.group-merge)
;; c08 folds: group-by then a per-group reduce, and merge-with over per-chunk count maps (the map-reduce shape).
;; args: <n>

(defn run [n]
  (let [xs (map #(mod (* % 7919) 100003) (range n))
        groups (group-by #(mod % 50) xs)
        per-group (into (sorted-map) (map (fn [[k vs]] [k (reduce + vs)]) groups))
        chunks (partition-all 4096 xs)
        counts (apply merge-with + (map (fn [c] (frequencies (map #(mod % 17) c))) chunks))]
    [(take 5 per-group) (reduce + (vals per-group)) (into (sorted-map) counts)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
