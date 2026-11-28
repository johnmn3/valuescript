(ns museum.particles)
;; c09 allocationless literal tuples (SBV probe g1): a 2-D particle stepped under gravity with a bounce; state
;; [x y vx vy] is loop state and the step returns [nx ny] from a let-destructured literal.
;; args: <n>

(defn run [steps]
  (loop [[x y vx vy] [0.0 100.0 3.0 0.0] i 0]
    (if (< i steps)
      (let [vy2 (- vy 0.01)
            [nx ny] [(+ x (* vx 0.01)) (+ y (* vy2 0.01))]]
        (if (< ny 0.0)
          (recur [nx (- ny) vx (* -0.9 vy2)] (inc i))
          (recur [nx ny vx vy2] (inc i))))
      (mapv #(format "%.6f" %) [x y vx vy]))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
