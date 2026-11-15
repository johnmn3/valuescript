;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p1 defrecord probe → `1 2 3 true #recprobe.B{:x 1, :y 2}` (the output is the ledger's; the forms are reconstructed).
;; expect: 1 2 3 true #recprobe.B{:x 1, :y 2}
(ns recprobe)
(defrecord B [x y])
(def b (->B 1 2))
(println (:x b) (:y b) (+ (:x b) (:y b)) (= b (->B 1 2)) b)
