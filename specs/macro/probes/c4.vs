(ns cj4.main)
(defmacro m [] (let [r (let [f conj] (f (list 1) 2))] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
