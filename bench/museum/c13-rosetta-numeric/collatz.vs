(ns museum.collatz)
;; c13 Rosetta hailstone / Project Euler 14: longest Collatz chain below n (loop/recur per start, max-key).
;; args: <n>   units: n starts

(defn chain-length [start]
  (loop [x start len 1]
    (if (= x 1) len (recur (if (even? x) (quot x 2) (inc (* 3 x))) (inc len)))))

(defn run [n]
  (let [best (apply max-key chain-length (range 1 n))]
    [[best (chain-length best)] n]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
