(ns museum.f6d-l3n)
;; step 2 decomposition: mfs computation with NAMED stage fns (direct callees)
;; instead of anonymous literals, range source, ->> spelling.
;; args: <n>

(defn sq [x] (* x x))
(defn ev [x] (even? x))
(defn md [x] (mod x 1000003))

(defn run [n]
  (->> (range n)
       (map sq)
       (filter ev)
       (map md)
       (reduce +)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
