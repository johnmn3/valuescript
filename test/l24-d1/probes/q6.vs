;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: "q6 OK" — a defn (not a def) called from a later form.
;; expect: 3
(ns q6)
(defn f [x] (+ x 1))
(println (f 2))
