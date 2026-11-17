;; (declare f) then a top-level do whose second defn is f: the minimal shape of the unroll double count. Clojure 1.12.0: D3 2 3
(ns d3)
(declare f)
(do (defn g [x] (f x)) (defn f [x] (inc x)))
(println "D3" (g 1) (f 2))
