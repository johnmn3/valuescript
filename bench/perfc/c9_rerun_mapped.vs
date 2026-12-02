;; a MAPPED reduce over a source that is not a vector: ns and allocations an element
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn sum-inc [c] (reduce + 0 (map inc c)))
(defn sum-odd [c] (reduce + 0 (filter odd? c)))
(defn mx-inc [c] (reduce max 0 (map inc c)))
(defn cnt [c] (reduce (fn [a _] (inc a)) 0 c))
(defn sum-d [c] (reduce + 0.0 c))
(defn row [nm n g]
  (g) (g)
  (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [r a] (allocs g)]
    (println "ROW" nm "ns/el med" (/ (double (med ts)) n) "allocs/el" (/ (double a) n) "=" r)))
(let [v (vec (range 1000)) l1 (apply list (range 1000)) lz (map inc (range 1000)) rg (range 1000) st (set (range 1000))
      dv (vec (map double (range 1000)))]
  (row "sum-inc of a list" 1000 #(sum-inc l1))
  (row "sum-inc of a lazy seq" 1000 #(sum-inc lz))
  (row "sum-inc of a held range" 1000 #(sum-inc rg))
  (row "sum-inc of a set" 1000 #(sum-inc st))
  (row "sum-odd of a list" 1000 #(sum-odd l1))
  (row "max-inc of a list" 1000 #(mx-inc l1))
  (row "count by a fn, a list" 1000 #(cnt l1))
  (row "count by a fn, a vector" 1000 #(cnt v))
  (row "sum of a vector of doubles from 0.0" 1000 #(sum-d dv))
  (row "sum of a list of doubles from 0.0" 1000 #(sum-d (apply list dv)))
  (println "DONE"))
