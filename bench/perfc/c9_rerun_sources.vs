;; a stage-less reduce over a source that is NOT a vector, as a program writes it: ns and allocations an element
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn sum [c] (reduce + 0 c))
(defn mx [c] (reduce max 0 c))
(defn seq-sum [xf v] (reduce + 0 (sequence xf v)))
(defn edu-sum [xf v] (reduce + 0 (eduction xf v)))
(defn row [nm n g]
  (g) (g)
  (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [r a] (allocs g)]
    (println "ROW" nm "ns/el med" (/ (double (med ts)) n) "allocs/el" (/ (double a) n) "=" r)))
(let [v (vec (range 1000)) l1 (apply list (range 1000)) l2 (apply list (range 10000))
      lz (map inc (range 1000)) rg (range 1000) st (set (range 1000)) xi (map inc) xf (comp (map inc) (filter odd?))]
  (row "sum of a 1,000-long list" 1000 #(sum l1))
  (row "sum of a 10,000-long list" 10000 #(sum l2))
  (row "sum of a realized lazy seq" 1000 #(sum lz))
  (row "sum of a held range" 1000 #(sum rg))
  (row "sum of a set" 1000 #(sum st))
  (row "max of a 1,000-long list" 1000 #(mx l1))
  (row "max of a vector" 1000 #(mx v))
  (row "sum of (sequence xf v), xf held" 1000 #(seq-sum xi v))
  (row "sum of (eduction xf v), xf held" 1000 #(edu-sum xf v))
  (println "DONE"))
