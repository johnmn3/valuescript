;; p2b_bar_rows — wave-8 P2b / U5(a), THE VECTOR DOOR's two bars: `(reduce + 0 v)` and `(reduce + 0 (map inc v))`, v a
;; parameter holding a persistent vector of 1,000 longs, and the same two with v built by a let in the defn. ns an element
;; (100 calls a timed run, 5 runs, median and min) and allocations an element (one call, the allocation tracker).
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2b_bar_rows.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)
        [_ a] (allocs one)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/el" (/ (double a) 1000))))
(defn sum [v] (reduce + 0 v))
(defn sum-inc [v] (reduce + 0 (map inc v)))
(defn sum-let [n] (let [v (vec (range n))] (reduce + 0 v)))
(defn sum-inc-let [n] (let [v (vec (range n))] (reduce + 0 (map inc v))))
(defn plain [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce + 0 v))) acc)))
(defn mapped [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce + 0 (map inc v)))) acc)))
(let [v (vec (range 1000))]
  (row "plain-reduce" 100000 #(plain v 100) #(sum v))
  (row "map-inc-reduce" 100000 #(mapped v 100) #(sum-inc v))
  ;; the let-bound twins include the vector's build (vec (range 1000)) in each call: read against the build alone
  (row "let-plain" 100000 #(loop [i 0 acc 0] (if (< i 100) (recur (inc i) (+ acc (sum-let 1000))) acc)) #(sum-let 1000))
  (row "let-map-inc" 100000 #(loop [i 0 acc 0] (if (< i 100) (recur (inc i) (+ acc (sum-inc-let 1000))) acc)) #(sum-inc-let 1000))
  (println "DONE"))
