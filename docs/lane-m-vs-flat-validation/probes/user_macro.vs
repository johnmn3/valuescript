(ns pm.main)
(defmacro twice [x] (list 'do x x))
(twice (println "macro ok"))
