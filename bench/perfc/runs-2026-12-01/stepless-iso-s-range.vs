(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn f [n] (reduce (fn [acc i] (+ acc i)) 0 (map inc (range n))))
(doseq [n [300 1000]] (let [[r a] (allocs #(f n))] (println "ISO s-range n" n "=>" r "allocs" a)))
