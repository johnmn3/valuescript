;; where — perf-C (2026-12-01): where a vector reduce's ~1,400 ns an element goes on the shipped pair, one thread.
;; Rows: ns an element (median, min of 5 timed runs of `reps` calls over a 1,000-long vector), allocations an element.
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn nth-loop [v] (let [n (count v)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nth v i)))) acc))))
(defn nth-only [v] (let [n (count v)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (nth v i)) x))))
(defn red-plain [v] (reduce + 0 v))
(defn red-fn [v] (reduce (fn [a x] (+ a x)) 0 v))
(defn red-inc [v] (reduce + 0 (map inc v)))
(defn dose [v] (let [a (atom 0)] (doseq [x v] (swap! a + x)) @a))
(defn seq-loop [v] (loop [s (seq v) acc 0] (if s (recur (next s) (+ acc (long (first s)))) acc)))
(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/el" (/ (double a) 1000))))
(defn rep [f v reps] (loop [i 0 acc nil] (if (< i reps) (recur (inc i) (f v)) acc)))
(let [v (vec (range 1000))]
  (println "CHECK" (nth-loop v) (red-plain v) (red-fn v) (red-inc v) (dose v) (seq-loop v))
  (row "nth-loop" 20000 #(rep nth-loop v 20) #(nth-loop v))
  (row "nth-only" 20000 #(rep nth-only v 20) #(nth-only v))
  (row "reduce-plain" 20000 #(rep red-plain v 20) #(red-plain v))
  (row "reduce-fn" 20000 #(rep red-fn v 20) #(red-fn v))
  (row "reduce-map-inc" 20000 #(rep red-inc v 20) #(red-inc v))
  (row "seq-loop" 20000 #(rep seq-loop v 20) #(seq-loop v))
  (row "doseq-atom" 20000 #(rep dose v 20) #(dose v))
  (println "DONE"))
