;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: "q4 OK" — the q2 arithmetic with no defs at all (locals only): the control.
;; expect: 3
(ns q4)
(let [a 1 b 2] (println (+ a b)))
