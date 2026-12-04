(ns museum.self-ref-fibs)
;; c20 lazy-chain fusion: the self-referential lazy-seq idiom, fibs defined in terms of itself (lazy-cat + map over
;; rest), taken mod a prime.
;; args: <n>

(def m 1000000007)
(def fibs (lazy-cat [0 1] (map #(mod (+ %1 %2) m) (rest fibs) fibs)))

(defn run [n]
  [(nth fibs (dec n)) (reduce + (take 1000 fibs))])

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
