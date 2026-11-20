;; j2: a class named only in a string (Class/forName) — a Q finding. Its
;; composition must be byte-identical before and after the fix.
(ns j2)

(def c (Class/forName "java.io.File"))
(println c)
