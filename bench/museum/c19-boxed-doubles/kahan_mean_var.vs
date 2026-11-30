(ns museum.kahan-mean-var)
;; c19 boxed doubles: Kahan-compensated sum and a sum of squares carried as four double loop locals.
;; args: <n>

(defn run [n]
  (loop [i 0 s 0.0 c 0.0 sq 0.0]
    (if (< i n)
      (let [x (/ (double (mod (* i 7919) 10007)) 7.0)
            y (- x c) t (+ s y)]
        (recur (inc i) t (- (- t s) y) (+ sq (* x x))))
      (let [mean (/ s n)] [(format "%.6f" mean) (format "%.4f" (- (/ sq n) (* mean mean)))]))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
