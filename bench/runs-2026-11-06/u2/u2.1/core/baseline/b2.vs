(ns b2)
(println "SEQ70" (count (vec (sequence (map inc) (range 70)))) (count (vec (sequence (map inc) (vec (range 70))))))
