;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: "q8 likewise (one unresolved)" — a string-valued def read by a later form.
;; expect: xy
(ns q8)
(def s "x")
(println (str s "y"))
