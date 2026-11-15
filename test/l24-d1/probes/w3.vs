;; Recipe B witness (docs/build-system/09-build-recipes.md, the four witnesses; plan coordinator 2026-10-29 7:33 PM): the form below is verbatim; the println is the observable.
;; Shape A: a map literal nested in a top-level def's init.
;; expect: 0 0
(ns w3)
(def x (atom {":pass" 0 ":fail" 0}))
(println (get @x ":pass") (get @x ":fail"))
