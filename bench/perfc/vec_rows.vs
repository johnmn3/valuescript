(ns perfc.vec-rows)
;; Perf-C probe, unit 2 step 1: where a vector source's cost is — the read, or the arithmetic on what it answers.
;; args: <n> <runs>.   VS_MAX_THREADS=1 VS_PAR=0 VS_F6=0 vs run bench/perfc/vec_rows.vs 100000 5

(defn nth-only [v n] (loop [i 0 c 0] (if (< i n) (recur (inc i) (if (nil? (nth v i)) c (inc c))) c)))
(defn nth-add [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v i))) acc)))
(defn nth-long-add [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nth v i)))) acc)))
(defn get-add [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get v i))) acc)))
(defn call-add [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (v i))) acc)))
(defn const-add [v n] (let [x (nth v 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc x)) acc))))
(defn long-const-add [v n] (let [x (long (nth v 7))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc x)) acc))))
(defn seq-walk [v n] (loop [s (seq v) acc 0] (if s (recur (next s) (+ acc (first s))) acc)))
(defn seq-walk-only [v n] (loop [s (seq v) c 0] (if s (recur (next s) (inc c)) c)))
(defn reduce-plain [v n] (reduce + 0 v))
(defn reduce-fn [v n] (reduce (fn [a x] (+ a x)) 0 v))
(defn reduce-long-fn [v n] (reduce (fn [a x] (+ a (long x))) 0 v))
(defn chain-long [v n] (reduce + 0 (map (fn [x] (+ (long x) 3)) v)))
(defn chain-count [v n] (count (filter some? v)))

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
      small (mapv (fn [i] (mod i 100)) (range n))]
  (row "nth-only" n runs #(nth-only v n))
  (row "nth-add" n runs #(nth-add v n))
  (row "nth-add-small" n runs #(nth-add small n))
  (row "nth-long-add" n runs #(nth-long-add v n))
  (row "get-add" n runs #(get-add v n))
  (row "call-add" n runs #(call-add v n))
  (row "const-add" n runs #(const-add v n))
  (row "long-const-add" n runs #(long-const-add v n))
  (row "seq-walk" n runs #(seq-walk v n))
  (row "seq-walk-only" n runs #(seq-walk-only v n))
  (row "reduce-plain" n runs #(reduce-plain v n))
  (row "reduce-fn" n runs #(reduce-fn v n))
  (row "reduce-long-fn" n runs #(reduce-long-fn v n))
  (row "chain-long" n runs #(chain-long v n))
  (row "chain-count" n runs #(chain-count v n))
  (println "DONE"))
