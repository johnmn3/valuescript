(ns app.main
  "docs/examples/app-jvm: the program that `vs dist jvm` packs into one runnable jar (Endive's JIT and the W7 runner inside)")

(println "hello from docs/examples/app-jvm" (reduce + (range 1000)))
