(ns t3.main)
(defn g [x] (h x))
(defn h [x] (+ x 1))
(println "T3" (g 1))
