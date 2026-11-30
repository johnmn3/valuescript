(ns museum.lazy-seq-deep)
;; c22 trap regression: a hand-written lazy-seq consumed 1M deep by reduce (fib_lazy's lazy-seq half), and the
;; interleave / partition shape of seq_combinators, kept separate so a trap names its shape.
;; args: <n>

(defn counter [i] (lazy-seq (cons i (counter (inc i)))))

(defn run [n]
  [(reduce + (take n (counter 0)))
   (reduce + (map #(reduce + %) (partition 3 1 (take n (interleave (range) (cycle [7 11 13]))))))])

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
