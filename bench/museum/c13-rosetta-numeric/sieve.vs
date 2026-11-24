(ns museum.sieve)
;; c13 Rosetta sieve of Eratosthenes, the set version: start from (set (range 2 n)), reduce disj the multiples.
;; args: <n>   units: n

(defn run [n]
  (let [primes (reduce (fn [s p] (if (s p) (reduce disj s (range (* p p) n p)) s))
                       (set (range 2 n))
                       (range 2 (inc (long (Math/sqrt n)))))]
    [[(count primes) (apply max primes) (reduce + primes)] n]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
