(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn f [n] (reduce (fn [acc x] (+ acc x)) 0 (vec (range n))))
(doseq [n [300 1000]] (let [[r a] (allocs #(f n))] (println "ISO z-vec n" n "=>" r "allocs" a)))
