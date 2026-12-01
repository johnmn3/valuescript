(ns perfc.p3-gate)
;; P3 step 1 hand gate: F1's indexed arm as it emits today (x untyped) against the two-loop shape (a long loop while the
;; elements are longs, handing (i, acc) to today's loop at the first element that is not).
;; args: <n> <runs>.   VS_MAX_THREADS=1 vs run bench/perfc/p3_gate.vs 100000 5

(defn chain [v n] (reduce + 0 (map (fn [x] (+ x 3)) v)))
(defn chain-long [v n] (reduce + 0 (map (fn [x] (+ (long x) 3)) v)))
(defn today [v n]
  (let [n (count v)]
    (loop [i 0 acc 0] (if (< i n) (let [x (nth v i)] (let [y (+ x 3)] (recur (inc i) (+ acc y)))) acc))))
(defn two [v n]
  (let [n (count v)]
    (loop [i 0 acc 0]
      (if (< i n)
        (let [x0 (nth v i)]
          (if (int? x0)
            (let [x (long x0)] (let [y (+ x 3)] (recur (inc i) (+ acc y))))
            (loop [i i acc acc] (if (< i n) (let [x (nth v i)] (let [y (+ x 3)] (recur (inc i) (+ acc y)))) acc))))
        acc))))
(defn cnt-today [v n]
  (let [n (count v)]
    (loop [i 0 acc 0] (if (< i n) (let [x (nth v i)] (if (some? x) (recur (inc i) (inc acc)) (recur (inc i) acc))) acc))))
(defn cnt-two [v n]
  (let [n (count v)]
    (loop [i 0 acc 0]
      (if (< i n)
        (let [x0 (nth v i)]
          (if (int? x0)
            (let [x (long x0)] (if (some? x) (recur (inc i) (inc acc)) (recur (inc i) acc)))
            (loop [i i acc acc] (if (< i n) (let [x (nth v i)] (if (some? x) (recur (inc i) (inc acc)) (recur (inc i) acc))) acc))))
        acc))))

(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n runs g]
  (let [ts (loop [i 0 acc []]
             (if (< i runs)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        _ (vs.core/start-alloc-tracking)
        r (g)
        allocs (reduce + (map :allocs (vs.core/stop-alloc-tracking)))
        per (fn [t] (/ (double t) n))]
    (println "ROW" nm (pr-str r) "med" (per (med ts)) "min" (per (apply min ts)) "max" (per (apply max ts))
             "allocs/el" (/ (double allocs) n))))

(let [n (parse-long (first *command-line-args*))
      runs (parse-long (second *command-line-args*))
      v (vec (range n))
      h (quot n 2)
      mixed (vec (concat (range h) [2.5 1/3] (range h)))
      dbl (mapv double (range n))]
  (row "chain" n runs #(chain v n))
  (row "chain-long" n runs #(chain-long v n))
  (row "today" n runs #(today v n))
  (row "two" n runs #(two v n))
  (row "two-mixed" n runs #(two mixed n))
  (row "today-mixed" n runs #(today mixed n))
  (row "two-dbl" n runs #(two dbl n))
  (row "today-dbl" n runs #(today dbl n))
  (row "cnt-today" n runs #(cnt-today v n))
  (row "cnt-two" n runs #(cnt-two v n))
  (println "DONE"))
