(ns perfc.source-rows)
;; Perf-C probe: the same fused chain over each way a program holds its source — written in place, a parameter, a let
;; local — for a range and a vector. One process, RUNS timed runs a row. args: <n> <runs>.
;; Run:  VS_MAX_THREADS=1 vs run bench/perfc/source_rows.vs 100000 5      (arms: VS_PAR=0, VS_F6=0)

(defn f [x] (+ x 3))

(defn range-inplace [n] (reduce + 0 (map f (range n))))
(defn range-param [r] (reduce + 0 (map f r)))
(defn range-local [n] (let [r (range n)] (reduce + 0 (map f r))))
(defn vec-param [v] (reduce + 0 (map f v)))
(defn vec-local [v0] (let [v v0] (reduce + 0 (map f v))))
(defn vec-plain-reduce [v] (reduce + 0 v))
(defn range-plain-reduce [r] (reduce + 0 r))
(defn vec-count [v] (count (filter even? (map f v))))
(defn vec-hand [v] (let [n (count v)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f (nth v i)))) acc))))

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
      r (range n)]
  (row "range-inplace" n runs #(range-inplace n))
  (row "range-param" n runs #(range-param r))
  (row "range-local" n runs #(range-local n))
  (row "vec-param" n runs #(vec-param v))
  (row "vec-local" n runs #(vec-local v))
  (row "vec-plain-reduce" n runs #(vec-plain-reduce v))
  (row "range-plain-reduce" n runs #(range-plain-reduce r))
  (row "vec-count" n runs #(vec-count v))
  (row "vec-hand" n runs #(vec-hand v))
  (println "DONE"))
