(def cmpf (fn [a b] (compare a b)))
(def base (reduce (fn [m i] (assoc m i (* 10 i))) (sorted-map-by cmpf) (range 200)))
(dotimes [round 4]
  (println "round" round)
  (doseq [k (range -2 210 13)] (get base k :miss))
  (println " ok"))
