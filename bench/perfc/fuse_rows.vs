(ns perfc.fuse-rows)
;; Perf-C scoreboard probe: the fuse-ab rows as Perf-B stated them (perfb/coordinator-updates UPDATES.md,
;; 2026-11-27 09:46 / 10:40 / 11:11 / 11:57 ET), one process, RUNS timed runs a row, n elements.
;; args: <n> <runs>. Prints one ROW line a row: name, answer, median ns/el, min, max, allocs/el (last run).
;; Run:  VS_MAX_THREADS=1 vs run bench/perfc/fuse_rows.vs 100000 5        (control arm: VS_F1=0 VS_F6=0)

(defn f [x] (+ x 3))

(defn r-hand [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f i))) acc)))
(defn r-sum [n] (reduce + 0 (map f (range n))))
(defn r-mfs [n] (reduce + 0 (map #(mod % 1000003) (filter even? (map #(* % %) (range n))))))
(defn r-count [n] (count (filter even? (map f (range n)))))
(defn r-count-tl [n] (->> (range n) (map f) (filter even?) count))
(defn r-first [n] (first (filter #(> % (- n 2)) (map f (range n)))))
(defn r-some [n] (some #(when (> % (+ n 1)) %) (map f (range n))))
(defn r-mapcat [n] (reduce + 0 (map f (mapcat (fn [x] [x (inc x)]) (range n)))))
(defn r-mapcat-filter [n] (reduce + 0 (filter even? (mapcat (fn [x] [x (inc x)]) (range n)))))
(defn r-take-while [n] (reduce + 0 (take-while #(< % n) (map f (range (* 2 n))))))
(defn r-take [n] (reduce + 0 (take n (map f (range (* 2 n))))))
(defn r-map-indexed [n] (reduce + 0 (map-indexed (fn [i x] (+ i x)) (range n))))
(defn r-closure [n] (let [k 7] (reduce + 0 (map #(+ % k) (filter even? (range n))))))
(defn r-param [n k] (reduce + 0 (map #(+ % k) (range n))))
(defn r-transduce [n] (transduce (comp (map f) (filter even?)) + 0 (range n)))
(defn r-into [n] (count (into [] (comp (map f) (filter even?)) (range n))))
(defn r-sequence [n] (reduce + 0 (sequence (comp (map f) (filter even?)) (range n))))
(defn r-max [n] (reduce max 0 (map f (range n))))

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
      runs (parse-long (second *command-line-args*))]
  (row "hand-loop" n runs #(r-hand n))
  (row "sum-map" n runs #(r-sum n))
  (row "map-filter-sum" n runs #(r-mfs n))
  (row "count-filter-map" n runs #(r-count n))
  (row "count-thread-last" n runs #(r-count-tl n))
  (row "first-filter" n runs #(r-first n))
  (row "some" n runs #(r-some n))
  (row "mapcat-map-sum" n runs #(r-mapcat n))
  (row "mapcat-filter" n runs #(r-mapcat-filter n))
  (row "take-while" n runs #(r-take-while n))
  (row "take" n runs #(r-take n))
  (row "map-indexed" n runs #(r-map-indexed n))
  (row "closure-local" n runs #(r-closure n))
  (row "param-read" n runs #(r-param n 7))
  (row "transduce" n runs #(r-transduce n))
  (row "into-xf" n runs #(r-into n))
  (row "sequence-reduce" n runs #(r-sequence n))
  (row "reduce-max" n runs #(r-max n))
  (println "DONE"))
