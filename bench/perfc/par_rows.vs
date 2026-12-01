(ns perfc.par-rows)
;; Perf-C probe: the parfuse rows at a size the split is worth — the same sites at --max-threads 1 and --max-threads 4.
;; args: <n> <runs>.   vs run --max-threads 4 bench/perfc/par_rows.vs 2000000 3

(defn f [x] (+ x 3))
(defn sum-map [n] (reduce + 0 (map f (range n))))
(defn mfs [n] (reduce + 0 (map #(mod % 1000003) (filter even? (map #(* % %) (range n))))))
(defn count-sink [n] (count (filter even? (map f (range n)))))
(defn max-map [n] (reduce max 0 (map f (range n))))
(defn closing [n] (let [k 7] (reduce + 0 (map #(+ % k) (filter even? (range n))))))
(defn xd [n] (transduce (comp (map f) (filter even?)) + 0 (range n)))
(defn vec-sum [v] (reduce + 0 (map f v)))
(defn vec-ordered [v] (reduce (fn [a x] (if (even? x) (+ a x) (- a 1))) 0 (map f v)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n runs g]
  (let [ts (loop [i 0 acc []]
             (if (< i runs)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)
        per (fn [t] (/ (double t) n))]
    (println "ROW" nm (pr-str r) "med" (per (med ts)) "min" (per (apply min ts)) "max" (per (apply max ts)))))

(let [n (parse-long (first *command-line-args*))
      runs (parse-long (second *command-line-args*))
      v (vec (range (quot n 10)))]
  (row "sum-map" n runs #(sum-map n))
  (row "map-filter-sum" n runs #(mfs n))
  (row "count-sink" n runs #(count-sink n))
  (row "max-map" n runs #(max-map n))
  (row "closing" n runs #(closing n))
  (row "transduce" n runs #(xd n))
  (row "vec-sum" (quot n 10) runs #(vec-sum v))
  (row "vec-ordered" (quot n 10) runs #(vec-ordered v))
  (println "DONE"))
