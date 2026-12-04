(ns app.main
  "docs/examples/app-static: the program that `vs dist static` turns into one statically linked executable")

(println "hello from docs/examples/app-static" (reduce + (range 1000)))
