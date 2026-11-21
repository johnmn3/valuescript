(ns probe-c )
(defn sw [n] (clojure.core/reduce + 0 (clojure.core/map inc (clojure.core/range n))))
(println "SUM" (sw 1000))
