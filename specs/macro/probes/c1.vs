(ns cj1.main)
(defmacro m [] (let [r (conj (list 1) 2)] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
