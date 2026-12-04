(ns app.main
  "docs/examples/lib's consumer: a program that requires the library greet.core from ../src (VS_CLJ_ROOTS=src)."
  (:require [greet.core :as greet]))

(let [who (or (first *command-line-args*) "world")]
  (println (greet/greeting who))
  (println (greet/shout who))
  (println (str "greet " greet/version)))
