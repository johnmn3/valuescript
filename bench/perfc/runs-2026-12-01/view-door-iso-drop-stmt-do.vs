(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn f [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r {:a i :b 2}] (let* [g (do (+ acc (+ (:a r) (:b r))))] (vs.core/rt-drop-own r) g))) acc)))
(doseq [n [300 1000]] (let [[r a] (allocs #(f n))] (println "ISO drop-stmt-do n" n "=>" r "allocs" a)))
