(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn f [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r [i 2]] (+ acc (+ (nth r 0) (nth r 1))))) acc)))
(doseq [n [300 1000]] (let [[r a] (allocs #(f n))] (println "ISO sum-vec n" n "=>" r "allocs" a)))
