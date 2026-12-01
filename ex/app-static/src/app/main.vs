(ns app.main
  "ex/app-static: the program that `vs dist static` turns into one statically linked executable")

(println "hello from ex/app-static" (reduce + (range 1000)))
