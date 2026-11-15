;; l24-d1: q2 `(def a 1) (def b 2) (println (+ a b))` → 3 (all-scoped: both unresolved, `unresolved callee lookup-value` ×2).
;; expect: 3
(ns q2)
(def a 1)
(def b 2)
(println (+ a b))
