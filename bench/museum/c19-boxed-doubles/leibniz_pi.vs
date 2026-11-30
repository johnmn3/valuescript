(ns museum.leibniz-pi)
;; c19 boxed doubles: the Leibniz series for pi in a loop/recur over a double accumulator and a double sign.
;; args: <n>

(defn run [n]
  (loop [k 0 sum 0.0 sign 1.0]
    (if (< k n)
      (recur (inc k) (+ sum (/ sign (+ 1.0 (* 2.0 k)))) (- sign))
      (format "%.12f" (* 4.0 sum)))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
