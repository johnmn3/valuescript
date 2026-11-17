(ns cj3.main)
(defmacro m [] (let [r (conj (list 1 2) 3)] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
