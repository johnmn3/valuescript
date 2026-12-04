(ns museum.fib-lazy)
;; c15 lazy-seq pipelines: Fibonacci mod 1e9+7 as a lazy-seq, and the same via iterate over a pair; map, filter,
;; take and reduce over both.
;; args: <n>   units: terms

(def m 1000000007)

(defn fib-seq [a b] (lazy-seq (cons a (fib-seq b (mod (+ a b) m)))))

(defn run [n]
  [[(reduce + (filter even? (take n (fib-seq 0 1))))
    (first (nth (iterate (fn [[a b]] [b (mod (+ a b) m)]) [0 1]) n))
    (count (filter #(zero? (mod % 3)) (take n (map first (iterate (fn [[a b]] [b (mod (+ a b) m)]) [0 1])))))] n])

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
