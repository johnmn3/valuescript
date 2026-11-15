;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: "q5 likewise (one unresolved)" — a def read from inside a defn in a later form.
;; expect: 10
(ns q5)
(def a 5)
(defn f [] (* a 2))
(println (f))
