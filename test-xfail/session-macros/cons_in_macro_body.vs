(ns v2.main)
(defmacro m [a] (list '+ a (count (cons 1 nil))))
(println "v2" (m 1))
