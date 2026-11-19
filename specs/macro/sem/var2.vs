(ns sem.var2)
(def ^:macro m4 (fn [form env x] (list (quote inc) x)))
(println "SEM" (m4 1) (:macro (meta (var m4))))
