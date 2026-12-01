(ns release.hello)
(println "hello from valuescript" (vec *command-line-args*) (reduce + (range 1000)))
