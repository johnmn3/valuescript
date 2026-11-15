;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p5 extend (a deftype extended to a protocol, no `(T. 8)` constructor use in the ledger's macros-only note).
;; expect: 5
(ns p5)
(defprotocol Sz (sz [x]))
(deftype T [a])
(extend-type T Sz (sz [x] (+ (.-a x) 1)))
(println (sz (T. 4)))
