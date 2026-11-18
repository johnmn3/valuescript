(ns sem.alt1)
(defn f2 [form env x] (list 'inc x))
(alter-meta! #'f2 assoc :macro true)
(println "SEM" (f2 1) (:macro (meta #'f2)))
