(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn r-sum [c] (reduce + 0 c))
(defn r-max [c] (reduce max 0 c))
(println "procs" (vs.core/prog--available-processors--0))
(doseq [n [100 1000]]
  (let [v (vec (range n)) rg (range n) l (apply list (range n))]
    (r-max v) (r-sum rg) (r-sum l)
    (println "n" n "max of a vector" (allocs (fn [] (r-max v))) "| sum of a held range" (allocs (fn [] (r-sum rg)))
             "| sum of a list" (allocs (fn [] (r-sum l))) "| max of a list" (allocs (fn [] (r-max l))))))
