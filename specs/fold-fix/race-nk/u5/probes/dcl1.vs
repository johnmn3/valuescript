;; a declared fn defined later, called through a fn defined before its defn (eve.flat.chunk's scan! shape, flat).
;; Clojure 1.12.0: DCL1 2 3
(ns dcl1)
(declare f)
(defn g [x] (f x))
(defn f [x] (inc x))
(println "DCL1" (g 1) (f 2))
