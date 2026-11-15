;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p2 deftype with `(T. 8)`.
;; expect: 8
(ns p2)
(deftype T [a])
(println (.-a (T. 8)))
