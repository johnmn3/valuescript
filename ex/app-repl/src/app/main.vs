(ns app.main
  "ex/app-repl: the program that `vs dist dynamic` links with the REPL compiled in; eval works at run time")

(println "hello from ex/app-repl" (reduce + (range 1000)))
(println "eval at run time:" (eval (read-string "(+ 1 2)")))
