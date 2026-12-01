(ns app.main
  "ex/app-jvm: the program that `vs dist jvm` packs into one runnable jar (Endive's JIT and the W7 runner inside)")

(println "hello from ex/app-jvm" (reduce + (range 1000)))
