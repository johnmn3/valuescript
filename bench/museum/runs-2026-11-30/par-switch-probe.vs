(defn f [x] (+ x 3))
(defn cs [n] (count (filter even? (map f (range n)))))
(let [n 100000 t0 (System/nanoTime) r (cs n) t1 (System/nanoTime)
      _ (vs.core/start-alloc-tracking) _ (cs n) a (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]
  (println "CS" r "ns/el" (/ (double (- t1 t0)) n) "allocs/el" (/ (double a) n)))
