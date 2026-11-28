(ns museum.f6d-l3e)
;; step 2 decomposition: mfs computation as (reduce + 0 (eduction (comp ...) (range n))).
;; args: <n>

(defn run [n]
  (reduce + 0 (eduction (comp (map #(* % %))
                              (filter even?)
                              (map #(mod % 1000003)))
                        (range n))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
