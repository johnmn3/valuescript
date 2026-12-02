;; xf_site_rows — perf-C (2026-12-01): compiled + sites whose stages are core's numeric ops, over a vector of longs at four
;; sizes (4: the fixed cost of a call), and the same pipelines held as VALUES at the two sizes the fold splits.
;; Rows: ns an element (median and min of 5 timed runs), allocations a call. Run at one thread and at four:
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<pair>] bin/vs run --max-threads N bench/perfc/xf_site_rows.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn sum [v] (reduce + 0 v))
(defn sum-inc [v] (reduce + 0 (map inc v)))
(defn sum-odd-inc [v] (reduce + 0 (filter odd? (map inc v))))
(defn sum-3 [v] (reduce + 0 (remove zero? (filter pos? (map dec v)))))
(defn td [xf v] (transduce xf + 0 v))
(defn rep [f v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (long (f v)))) acc)))
(defn rep2 [xf v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (long (td xf v)))) acc)))
(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/call" a)))
(println "procs" (vs.core/prog--available-processors--0))
(let [v0 (vec (range 4)) v1 (vec (range 1000)) v2 (vec (range 65536)) v3 (vec (range 1048576))
      xi (map inc) xfi (comp (map inc) (filter odd?))]
  (println "CHECK" (sum v0) (sum-inc v0) (sum-inc v1) (sum-inc v2) (sum-inc v3) (sum-odd-inc v2) (sum-3 v2) (td xi v2) (td xfi v3))
  (row "sum 4" 400000 #(rep sum v0 100000) #(sum v0))
  (row "sum-inc 4" 400000 #(rep sum-inc v0 100000) #(sum-inc v0))
  (row "sum-inc 1,000" 100000 #(rep sum-inc v1 100) #(sum-inc v1))
  (row "sum-inc 65,536" 655360 #(rep sum-inc v2 10) #(sum-inc v2))
  (row "sum-inc 1,048,576" 3145728 #(rep sum-inc v3 3) #(sum-inc v3))
  (row "sum-odd-inc 1,000" 100000 #(rep sum-odd-inc v1 100) #(sum-odd-inc v1))
  (row "sum-odd-inc 1,048,576" 3145728 #(rep sum-odd-inc v3 3) #(sum-odd-inc v3))
  (row "sum-3 1,000" 100000 #(rep sum-3 v1 100) #(sum-3 v1))
  (row "held map-inc 4" 400000 #(rep2 xi v0 100000) #(td xi v0))
  (row "held map-inc 1,000" 100000 #(rep2 xi v1 100) #(td xi v1))
  (row "held map-inc 1,048,576" 3145728 #(rep2 xi v3 3) #(td xi v3))
  (row "held inc-odd 1,048,576" 3145728 #(rep2 xfi v3 3) #(td xfi v3))
  (println "DONE"))
