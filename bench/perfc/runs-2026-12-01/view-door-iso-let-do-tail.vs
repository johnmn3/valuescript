(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn f [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r {:a i :b 2}] (do (+ acc (+ (clojure.core/get r :a) (clojure.core/get r :b)))))) acc)))
(doseq [n [300 1000]] (let [[r a] (allocs #(f n))] (println "ISO let-do-tail n" n "=>" r "allocs" a)))
