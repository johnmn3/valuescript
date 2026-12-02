(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn f [n] (reduce + 0 (range n)))
(doseq [n [300 1000]] (let [[r a] (allocs #(f n))] (println "ISO core-plus n" n "=>" r "allocs" a)))
