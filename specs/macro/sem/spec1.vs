(ns sem.spec1)
(defmacro if [& _] :never)
(println "SEM" (if true :special :no))
