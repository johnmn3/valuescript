;; THE VIEW, IN FLIGHT — the rows as a program writes them (perf-C, 2026-12-01). ns and allocations a unit, median of 5.
(defrecord R [a b])
(deftype T [a b])
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g] (vs.core/start-alloc-tracking) (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn rec-field [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc))))
(defn rec-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b (R. i 2)))) acc)))
(defn rec-two [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [p (R. i 1) q (R. 2 i)] (+ acc (+ (:a p) (:b q))))) acc)))
(defn typ-field [n] (let [t (T. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-a t))) acc))))
(defn typ-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-b (T. i 2)))) acc)))
;; the instance is still named (count r): it is built, and its field reads are the locals
(defn rec-named [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) (+ acc (count r))))))
;; a record that arrives from elsewhere: not this unit's (the read through the persistent layout is the next one)
(defn rec-arrives [r n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn row [nm n g]
  (g) (g)
  (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [r a] (allocs g)]
    (println "ROW" nm "ns" (/ (double (med ts)) n) "allocs" (/ (double a) n) "=" r)))
(let [n 100000 r (R. 5 2)]
  (row "record-field (:a r), built in the frame" n #(rec-field n))
  (row "record-new (:b (R. i 2))" n #(rec-new n))
  (row "two records a pass" n #(rec-two n))
  (row "deftype-field (.-a t), built in the frame" n #(typ-field n))
  (row "deftype-new (.-b (T. i 2))" n #(typ-new n))
  (row "record still named (built once)" n #(rec-named n))
  (row "record that arrives as an argument (not this unit)" n #(rec-arrives r n)))
(println "DONE")
