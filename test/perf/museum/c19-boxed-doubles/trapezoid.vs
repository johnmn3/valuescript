(ns museum.trapezoid)
;; c19 boxed doubles: trapezoid integration of a polynomial as reduce + over map of doubles (a seq of boxed values).
;; args: <n>

(defn f [x] (+ (* x x x) (* -2.0 x x) 0.5))

(defn run [n]
  (let [h (/ 2.0 n)
        inner (reduce + (map #(f (* h %)) (range 1 n)))]
    (format "%.10f" (* h (+ inner (/ (+ (f 0.0) (f 2.0)) 2.0))))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
