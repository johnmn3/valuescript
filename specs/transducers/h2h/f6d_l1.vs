(ns museum.f6d-l1)
;; step 2 decomposition: stage ladder, 1 stage (map), range source, ->> spelling.
;; args: <n>

(defn run [n]
  (->> (range n)
       (map #(* % %))
       (reduce +)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
