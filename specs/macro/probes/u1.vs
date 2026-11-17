(ns su1.main)
(defmacro m [] (let [r `(foo ~@[2 3])] (list (quote quote) r)))
(println "SU" (pr-str (m)))
