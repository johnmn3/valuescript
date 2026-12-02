;; doseq_rows — perf-C (2026-12-01): doseq as a program writes it, over a vector of longs, a list and a range.
;; Rows: ns an element (median and min of 5 timed runs), allocations a call. One thread:
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<pair>] bin/vs run --max-threads 1 bench/perfc/doseq_rows.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
;; the walk with a body that only tests its element
(defn d-find [c k] (let [a (atom nil)] (doseq [x c] (when (= x k) (reset! a x))) @a))
;; the walk with an atom write an element
(defn d-swap [c] (let [a (atom 0)] (doseq [x c] (swap! a + x)) @a))
;; two bindings: the inner vector walked once an outer element
(defn d-nested [c inner] (let [a (atom nil)] (doseq [x c y inner] (when (= y -1) (reset! a x))) @a))
(defn rep1 [f a b reps] (loop [i 0 x nil] (if (< i reps) (recur (inc i) (f a b)) x)))
(defn rep0 [f a reps] (loop [i 0 x nil] (if (< i reps) (recur (inc i) (f a)) x)))
(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/call" a)))
(let [v1 (vec (range 1000)) v2 (vec (range 100000)) l1 (apply list (range 1000)) in (vec (range 100))]
  (println "CHECK" (d-find v1 999) (d-find v2 99999) (d-find l1 999) (d-find (range 1000) 999) (d-swap v1) (d-nested v1 in))
  (row "walk vector 1,000" 100000 #(rep1 d-find v1 999 100) #(d-find v1 999))
  (row "walk vector 100,000" 500000 #(rep1 d-find v2 99999 5) #(d-find v2 99999))
  (row "walk list 1,000" 20000 #(rep1 d-find l1 999 20) #(d-find l1 999))
  (row "walk range 1,000" 20000 #(rep1 d-find (range 1000) 999 20) #(d-find (range 1000) 999))
  (row "nested 1,000 x 100" 500000 #(rep1 d-nested v1 in 5) #(d-nested v1 in))
  (row "swap! vector 1,000" 10000 #(rep0 d-swap v1 10) #(d-swap v1))
  (println "DONE"))
