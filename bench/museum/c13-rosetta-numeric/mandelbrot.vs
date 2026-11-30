(ns museum.mandelbrot)
;; c13 Rosetta mandelbrot: count grid points that stay bounded for 50 iterations (loop/recur over doubles),
;; and a checksum of escape counts.
;; args: <side>   units: side^2 points

(defn escape [cr ci]
  (loop [zr 0.0 zi 0.0 k 0]
    (if (and (< k 50) (<= (+ (* zr zr) (* zi zi)) 4.0))
      (recur (+ (- (* zr zr) (* zi zi)) cr) (+ (* 2.0 zr zi) ci) (inc k))
      k)))

(defn run [side]
  (let [ks (for [y (range side) x (range side)]
             (escape (- (* 3.0 (/ (double x) side)) 2.0) (- (* 2.0 (/ (double y) side)) 1.0)))]
    [[(count (filter #(= 50 %) ks)) (reduce + ks)] (* side side)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
