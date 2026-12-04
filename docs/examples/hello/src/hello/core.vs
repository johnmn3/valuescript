(ns hello.core
  "docs/examples/hello: the simplest VS project — one namespace, run with `vs run`.")

(defn greeting [who] (str "Hello, " who "!"))

(println (greeting (or (first *command-line-args*) "world")))
