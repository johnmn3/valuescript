;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p4 user defmacro with syntax-quote → 4.
;; expect: 4
(ns p4)
(defmacro twice [x] `(+ ~x ~x))
(println (twice 2))
