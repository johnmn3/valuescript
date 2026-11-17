(ns cj7.main)
(defmacro m [] (let [r (conj nil 2)] (list (quote quote) r)))
(println "CJ" (pr-str (m)))
