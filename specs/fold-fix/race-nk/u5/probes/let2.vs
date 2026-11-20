;; the same with a bare let and no recursion. Clojure 1.12.0: LT2 6
(ns lt2)
(let [k 2]
  (defn g [n] (* n k)))
(println "LT2" (g 3))
