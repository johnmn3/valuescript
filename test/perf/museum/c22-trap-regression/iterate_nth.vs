(ns museum.iterate-nth)
;; c22 trap regression: nth into an iterate over a pair, 1M deep (fib_lazy trapped at n=1,000,000 on a1e26109;
;; this is its iterate half).
;; args: <n>

(defn run [n]
  (first (nth (iterate (fn [[a b]] [b (mod (+ a b) 1000000007)]) [0 1]) n)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
