(ns atat)
(let [a (atom (atom 5))] (println "ATOM" @@a (deref (deref a))))
(println "READ" (pr-str (read-string "@@a")) (pr-str (read-string "@(deref a)")))
(println "QUOTE" (pr-str '@@a))
