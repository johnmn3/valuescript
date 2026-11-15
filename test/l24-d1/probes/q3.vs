;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: "q3, q5, q8 likewise (one unresolved)" — a def read by a LATER top-level form: one def, one reader.
;; expect: 2
(ns q3)
(def a 1)
(println (+ a 1))
