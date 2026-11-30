;; p2_route_rows — wave-8 P2 / U5(a): which lowering takes `(reduce + 0 v)` and `(reduce + 0 (map inc v))` over a vector held by a
;; parameter, on the default switches. Run it under VS_F6=0, VS_PAR=0, VS_F1=0 beside the default: the switch whose removal changes
;; the row is the route the default takes. ns an element, v of 1,000 longs, 100 calls a timed run.
;;   VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_route_rows.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))
(defn plain [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce + 0 v))) acc)))
(defn mapped [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce + 0 (map inc v)))) acc)))
(let [v (vec (range 1000))]
  (row "plain-reduce" 100000 #(plain v 100))
  (row "map-inc-reduce" 100000 #(mapped v 100))
  (println "DONE"))
