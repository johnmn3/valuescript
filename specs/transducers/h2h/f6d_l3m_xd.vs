(ns museum.f6d-l3m-xd)
;; step 2 decomposition: 3 stages, all maps, transduce spelling.
;; args: <n>

(defn run [n]
  (transduce (comp (map #(* % %))
                   (map #(mod % 1000003))
                   (map inc))
             + 0 (range n)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
