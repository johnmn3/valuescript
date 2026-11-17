(ns cj8.main)
(defmacro m [] (let [r (conj [1] 2 3)] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
