;; l24-d1: p9 `(def d (let [q 40] (+ q 2)))` → 42 (core-only scoped printed a raw slab offset, 12161355: hole (c)).
;; expect: 42
(ns p9)
(def d (let [q 40] (+ q 2)))
(println d)
