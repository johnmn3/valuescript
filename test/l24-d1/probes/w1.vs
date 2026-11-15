;; Recipe B witness (docs/build-system/09-build-recipes.md, the four witnesses; plan coordinator 2026-10-29 7:33 PM): the form below is verbatim; the println is the observable.
;; Shape: deftype (the p2/p3/p5 family).
;; expect: ok
(ns w1)
(deftype T [])
(println "ok")
