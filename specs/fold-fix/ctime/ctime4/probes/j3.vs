;; j3: (slurp …) beside a GENUINE Java spelling — the io rule must still
;; compose clojure.java.io + its chain after the fix.
(ns j3)

(def t (slurp "x.txt"))
(def f (java.io.File. "y"))
(println t)
