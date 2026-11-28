(ns museum.f6d-l2m)
;; step 2 decomposition: 2 stages, both maps (stage 2 kind = map), range source, ->> spelling.
;; args: <n>

(defn run [n]
  (->> (range n)
       (map #(* % %))
       (map #(mod % 1000003))
       (reduce +)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
