(ns u3.main)
(defmacro mv [a & r] (list '+ a (count r)))
(println "u3" (mv 1))
