(ns hello.core
  "ex/hello: the simplest VS project — one namespace, run with `vs run`.")

(defn greeting [who] (str "Hello, " who "!"))

(println (greeting (or (first *command-line-args*) "world")))
