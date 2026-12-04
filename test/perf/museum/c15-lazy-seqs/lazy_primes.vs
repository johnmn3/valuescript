(ns museum.lazy-primes)
;; c15 lazy-seq pipelines: an infinite lazy prime sequence by trial division against the primes found so far
;; (self-referential lazy-seq), take n.
;; args: <n>   units: primes

(def primes
  (letfn [(prime? [x] (every? #(pos? (mod x %)) (take-while #(<= (* % %) x) primes)))
          (from [x] (lazy-seq (if (prime? x) (cons x (from (inc x))) (from (inc x)))))]
    (cons 2 (from 3))))

(defn run [n]
  (let [ps (take n primes)]
    [[(last ps) (reduce + ps)] n]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
