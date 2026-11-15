;; Recipe B witness (docs/build-system/09-build-recipes.md, the four witnesses; plan coordinator 2026-10-29 7:33 PM): the form below is verbatim; the println is the observable.
;; Shape A: a vector literal nested in a top-level def's init.
;; expect: []
(ns w2)
(def x (atom []))
(println @x)
