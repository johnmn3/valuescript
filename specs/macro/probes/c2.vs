(ns cj2.main)
(defmacro m [] (let [r (conj '(1) 2)] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
