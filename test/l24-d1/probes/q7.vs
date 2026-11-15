;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: "q7 OK" — q2's two defs and the read inside ONE top-level form.
;; expect: 3
(ns q7)
(do (def a 1) (def b 2) (println (+ a b)))
