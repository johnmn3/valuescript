(ns museum.atom-map-accum)
;; c16 swap! on an unshared atom: a map atom local to the fn, one swap! update (fnil) per element, read once at the end.
;; args: <n>

(defn run [n]
  (let [acc (atom {})]
    (doseq [i (range n)]
      (swap! acc update (mod (* i 31) 101) (fnil + 0) i))
    (let [m @acc]
      [(count m) (reduce + (vals m)) (get m 7)])))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
