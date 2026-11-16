(ns pj)
(defn g9 [] (let [b (neg? 5)] b))
(defn hi [] (let [v (g9)] v))
(println "hi" (hi))
