;; l24-d1: q1 `(do (def a 1))` then `(println a)` → 1.
;; expect: 1
(ns q1)
(do (def a 1))
(println a)
