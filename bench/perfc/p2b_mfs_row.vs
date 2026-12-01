;; p2b_mfs_row — fuse_rows' map-filter-sum alone (and sum-map beside it), for an interleaved base / probe A-B of the one row
;; P2b's first line read slower. ns an element, n = 100,000, 7 runs, median and min.
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2b_mfs_row.vs
(defn f [x] (+ x 3))
(defn r-sum [n] (reduce + 0 (map f (range n))))
(defn r-mfs [n] (reduce + 0 (map #(mod % 1000003) (filter even? (map #(* % %) (range n))))))
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 7)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))]
    (println "ROW" nm (g) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))
(let [n 100000]
  (row "map-filter-sum" n #(r-mfs n))
  (row "sum-map" n #(r-sum n))
  (println "DONE"))
