(ns x3.main)
(defmacro m [a] (list '+ a (count (conj (list 1) 2))))
(println "x3" (m 1))
