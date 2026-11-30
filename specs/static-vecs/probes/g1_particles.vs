(ns sbv-g1-particles)
;; generality probe 1 (not 1BRC): a 2-D particle stepped under gravity with a bounce, state [x y vx vy] as loop state,
;; and the step's [nx ny] from a let-destructured literal. Prints the end state, the run's allocs and ms.
(defn sim [steps]
  (loop [[x y vx vy] [0.0 100.0 3.0 0.0] i 0]
    (if (< i steps)
      (let [vy2 (- vy 0.01)
            [nx ny] [(+ x (* vx 0.01)) (+ y (* vy2 0.01))]]
        (if (< ny 0.0)
          (recur [nx (- ny) vx (* -0.9 vy2)] (inc i))
          (recur [nx ny vx vy2] (inc i))))
      [x y vx vy])))
(sim 10)
(vs.core/start-alloc-tracking)
(def t0 (System/nanoTime))
(def r (sim 1000000))
(def t1 (System/nanoTime))
(def a (reduce + (map :allocs (vs.core/stop-alloc-tracking))))
(println "G1 state" (pr-str r) "allocs" a "ms" (quot (- t1 t0) 1000000))
