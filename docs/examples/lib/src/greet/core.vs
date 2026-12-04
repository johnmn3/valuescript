(ns greet.core
  "docs/examples/lib: a small VS library. Pure functions only — its capability budget (bazel.vs.edn :caps) is the runtime's
   baseline and nothing more.")

(def version "1.0.0")

(defn greeting
  "the greeting for who"
  [who]
  (str "Hello, " who "!"))

(defn shout
  "the greeting, upper-cased"
  [who]
  (.toUpperCase (greeting who)))
