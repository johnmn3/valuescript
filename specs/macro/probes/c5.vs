(ns cj5.main)
(defmacro m [] (let [r (vs.core/prog--conj (list 1) 2)] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
