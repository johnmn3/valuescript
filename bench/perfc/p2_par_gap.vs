;; p2_par_gap — wave-8 P2 / U5(a), step A: where PAR's sequential arm loses 930 ns an element on a vector seed. Four shapes of
;; (reduce + 0 (map inc v)), v a parameter holding 1,000 longs, run with VS_PAR=0 so nothing wraps them (par-emit builds (b)):
;;   (a) the site directly in the defn — F1's loop with PAR off
;;   (b) behind a closure over a let temp, as par-emit builds its sequential arm (pq over ps)
;;   (c) a let temp, no closure
;;   (d) the closure, no temp
;; ns and allocations an element, 100 calls a timed run.
;;   VS_PAR=0 VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_par_gap.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs-of [g] (vs.core/start-alloc-tracking) (g) (reduce + (map :allocs (vs.core/stop-alloc-tracking))))
(defn row [nm n g]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)
        al (allocs-of g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/el" (/ (double al) n))))
(defn a-direct [v] (reduce + 0 (map inc v)))
(defn b-closure-temp [v] (let [ps v q (fn [] (reduce + 0 (map inc ps)))] (q)))
(defn c-temp [v] (let [ps v] (reduce + 0 (map inc ps))))
(defn d-closure [v] (let [q (fn [] (reduce + 0 (map inc v)))] (q)))
(defn reps [f v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f v))) acc)))
(let [v (vec (range 1000))]
  (row "a-direct" 100000 #(reps a-direct v 100))
  (row "b-closure-temp" 100000 #(reps b-closure-temp v 100))
  (row "c-temp" 100000 #(reps c-temp v 100))
  (row "d-closure" 100000 #(reps d-closure v 100))
  (println "DONE"))
