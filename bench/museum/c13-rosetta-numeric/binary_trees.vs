(ns museum.binary-trees)
;; c13 benchmarks-game binary-trees: trees as nested 2-vectors, built and checked recursively at depths 4..n.
;; args: <max-depth>   units: nodes built

(defn make-tree [d] (if (zero? d) [nil nil] [(make-tree (dec d)) (make-tree (dec d))]))
(defn check [[l r]] (if l (+ 1 (check l) (check r)) 1))

(defn run [max-depth]
  (let [rows (for [d (range 4 (inc max-depth) 2)]
               (let [iters (bit-shift-left 1 (+ (- max-depth d) 4))]
                 [iters d (reduce + (map (fn [_] (check (make-tree d))) (range iters)))]))
        nodes (reduce + (map (fn [[iters d _]] (* iters (dec (bit-shift-left 1 (inc d))))) rows))]
    [[(check (make-tree (inc max-depth))) rows] nodes]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
