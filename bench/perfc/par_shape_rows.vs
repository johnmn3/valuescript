(ns perfc.par-shape-rows)
;; Perf-C probe: PAR's emission written by hand, before and after the seed fix, so the shipped compiler prices both
;; shapes without a pair. Run with VS_PAR=0 VS_F6=0 (F1 lowers each inner site as par-inner-emit does; nothing wraps
;; it again). args: <n> <runs>.   VS_MAX_THREADS=1 VS_PAR=0 VS_F6=0 vs run bench/perfc/par_shape_rows.vs 100000 5

(defn f [x] (+ x 3))

;; par-emit's sequential arm today: INIT and a fn F through let temps, the loop inside the rerun thunk
(defn sum-before [n] (let [pi 0 ps (range n) pq (fn [] (reduce + pi (map f ps)))] (pq)))
(defn count-before [n] (let [pf (fn [c _] (inc c)) pi 0 ps (range n) pq (fn [] (reduce pf pi (filter even? (map f ps))))] (pq)))
(defn closing-before [n] (let [k 7 pi 0 ps (range n) pq (fn [] (reduce + pi (map #(+ % k) (filter even? ps))))] (pq)))
;; the same with the site as written: the literal seed and the fn literal in the sequential site, still in the thunk
(defn sum-after [n] (let [pi 0 ps (range n) pq (fn [] (reduce + 0 (map f ps)))] (pq)))
(defn count-after [n] (let [pf (fn [c _] (inc c)) pi 0 ps (range n) pq (fn [] (reduce (fn [c _] (inc c)) 0 (filter even? (map f ps))))] (pq)))
(defn closing-after [n] (let [k 7 pi 0 ps (range n) pq (fn [] (reduce + 0 (map #(+ % k) (filter even? ps))))] (pq)))
;; and with the sequential site outside the thunk (no closure on the sequential path)
(defn sum-inline [n] (let [pi 0 ps (range n)] (reduce + 0 (map f ps))))
(defn count-inline [n] (let [pi 0 ps (range n)] (reduce (fn [c _] (inc c)) 0 (filter even? (map f ps)))))
(defn closing-inline [n] (let [k 7 pi 0 ps (range n)] (reduce + 0 (map #(+ % k) (filter even? ps)))))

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
  (row "sum-before" n runs #(sum-before n))
  (row "sum-after" n runs #(sum-after n))
  (row "sum-inline" n runs #(sum-inline n))
  (row "count-before" n runs #(count-before n))
  (row "count-after" n runs #(count-after n))
  (row "count-inline" n runs #(count-inline n))
  (row "closing-before" n runs #(closing-before n))
  (row "closing-after" n runs #(closing-after n))
  (row "closing-inline" n runs #(closing-inline n))
  (println "DONE"))
