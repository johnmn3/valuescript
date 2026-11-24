(ns museum.spectral-norm)
;; c13 Rosetta / benchmarks-game spectral-norm with mapv over ranges: 10 rounds of A^T A u.
;; args: <n>   units: n^2 * 40 matrix-element evaluations

(defn a [i j] (/ 1.0 (+ (quot (* (+ i j) (+ i j 1)) 2) i 1)))

(defn mul-av [v n] (mapv (fn [i] (reduce + (map-indexed (fn [j x] (* (a i j) x)) v))) (range n)))
(defn mul-atv [v n] (mapv (fn [i] (reduce + (map-indexed (fn [j x] (* (a j i) x)) v))) (range n)))
(defn mul-atav [v n] (mul-atv (mul-av v n) n))

(defn run [n]
  (let [[u v] (nth (iterate (fn [[u _]] (let [v (mul-atav u n)] [(mul-atav v n) v])) [(vec (repeat n 1.0)) nil]) 10)
        vbv (reduce + (map * u v))
        vv (reduce + (map * v v))]
    [(format "%.9f" (Math/sqrt (/ vbv vv))) (* n n 40)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
