;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p3 defprotocol (all-scoped: V 1 0 1377 emit-gap + G 1 NDO).
;; expect: 7
(ns p3)
(defprotocol Greet (greet [this]))
(deftype G [n] Greet (greet [this] (+ n 1)))
(println (greet (G. 6)))
