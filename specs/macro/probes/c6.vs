(ns cj6.main)
(defmacro m [] (let [r (conj (vs.core/prog--list--1 1) 2)] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
