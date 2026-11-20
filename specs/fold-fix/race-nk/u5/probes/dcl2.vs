;; the same inside a top-level `do`, private fns, as eve.flat.chunk writes it (#?(:clj (do (defn- scan-map! …) (defn- scan! …))).
;; Clojure 1.12.0: DCL2 2 3
(ns dcl2)
(declare f)
(do
(defn- g [x] (f x))
(defn- f [x] (inc x)))
(defn h [x] (g x))
(println "DCL2" (h 1) (f 2))
