;; xf_held_rows — perf-C (2026-12-01): pipelines COMPOSED AT RUN TIME — the transducer arrives as a value, so no site can
;; fuse it — over a 1,000-long vector of longs. The baseline for the chunk-level step (the cursor contract's driver B).
;; Rows: ns an element (median and min of 5 timed runs of 20 calls), allocations an element.
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<pair>] bin/vs run --max-threads 1 bench/perfc/xf_held_rows.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn td [xf v] (transduce xf + 0 v))
(defn td-conj [xf v] (count (transduce xf conj [] v)))
(defn into-v [xf v] (count (into [] xf v)))
(defn seq-sum [xf v] (reduce + 0 (sequence xf v)))
(defn edu-sum [xf v] (reduce + 0 (eduction xf v)))
(defn plain [v] (reduce + 0 v))
(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/el" (/ (double a) 1000))))
(defn rep2 [f a b reps] (loop [i 0 x nil] (if (< i reps) (recur (inc i) (f a b)) x)))
(defn rep1 [f a reps] (loop [i 0 x nil] (if (< i reps) (recur (inc i) (f a)) x)))
(let [v (vec (range 1000))
      xf1 (map inc)
      xf2 (comp (map inc) (filter odd?))
      xf3 (comp (filter odd?) (map (fn [x] (* 2 x))) (take 400))
      xf4 (comp (map inc) (map inc) (map inc) (map inc))
      ;; the same stages with the program's own fns in place of core's fn values
      xf5 (map (fn [x] (+ x 1)))
      xf6 (comp (map (fn [x] (+ x 1))) (filter (fn [x] (odd? x))))
      xf7 (comp (map (fn [x] (+ x 1))) (map (fn [x] (+ x 1))) (map (fn [x] (+ x 1))) (map (fn [x] (+ x 1))))]
  (println "CHECK" (td xf1 v) (td xf2 v) (td xf3 v) (td xf4 v) (td-conj xf1 v) (into-v xf2 v) (seq-sum xf1 v) (edu-sum xf2 v) (plain v))
  (row "reduce + 0 v (no xf)" 20000 #(rep1 plain v 20) #(plain v))
  (row "transduce (map inc) +" 20000 #(rep2 td xf1 v 20) #(td xf1 v))
  (row "transduce (comp map filter) +" 20000 #(rep2 td xf2 v 20) #(td xf2 v))
  (row "transduce (comp filter map take) +" 20000 #(rep2 td xf3 v 20) #(td xf3 v))
  (row "transduce four maps +" 20000 #(rep2 td xf4 v 20) #(td xf4 v))
  (row "transduce (map (fn [x] (+ x 1))) +" 20000 #(rep2 td xf5 v 20) #(td xf5 v))
  (row "transduce (comp map filter), own fns, +" 20000 #(rep2 td xf6 v 20) #(td xf6 v))
  (row "transduce four maps, own fns, +" 20000 #(rep2 td xf7 v 20) #(td xf7 v))
  (row "transduce (map inc) conj []" 20000 #(rep2 td-conj xf1 v 20) #(td-conj xf1 v))
  (row "into [] (comp map filter)" 20000 #(rep2 into-v xf2 v 20) #(into-v xf2 v))
  (row "reduce + (sequence (map inc) v)" 20000 #(rep2 seq-sum xf1 v 20) #(seq-sum xf1 v))
  (row "reduce + (eduction (comp map filter) v)" 20000 #(rep2 edu-sum xf2 v 20) #(edu-sum xf2 v))
  (println "DONE"))
