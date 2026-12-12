;; binding_holds_shape_proof.vs — the program binding_holds_emit.py compiles to exercise the CALL-SHAPE scalar exclusion under
;; `compile pair` (L04 MF1 round 3, the round-2b audit's M-2 / N8). The exclusion reads a callee as the CORE's own raw operation:
;; `vs.core/+`, `vs.core/inc`, `vs.core/*` and `vs.core/<`, spelled by their qualified names, which resolve to the core's own rows
;; (analyzer.vs num-full-name). A bare `+` / `inc` / `*` is Clojure's checked operation and nothing is excluded by shape
;; (binding_holds_proof.vs). Until type-system unit N this file reached the raw rows through the language marker on its ns form
;; and spelled them bare; unit N removed the marker (UN §3 N.6), so the file spells them qualified. The namespace is
;; `vs.hold-shape` (round 4, the round-3 audit's N4). EXPECT's module indexes and counts for this file are re-measured on L2's
;; pair: the marked ns form had no host-call frame, so the fn modules may move by one.
(ns vs.hold-shape)

;; a loop whose counter is a literal fed by `inc`: scalar-only, neither held at the init nor at the recur
(defn shape-loop [m]
  (loop [i 0]
    (if (vs.core/< i 3) (recur (vs.core/inc i)) (get m i))))

;; a number by shape (arithmetic over host operands) typed raw: neither held nor released
(defn shape-num [m]
  (let [s (vs.core/+ (get m 0) (get m 1))]
    (get m s)))

;; a UNARY + and a UNARY * are the identity — Clojure's `(+ x)` and `(* x)` are x itself, an offset that may lie in an adopted
;; page — so both are held like any value (the audit's N8: `(* x)` had been classed a scalar)
(defn shape-id [m]
  (let [u (vs.core/+ (get m 0))
        v (vs.core/* (get m 1))]
    (get u v)))

;; a value no shape excludes: held
(defn shape-get [m]
  (let [x (get m 0)]
    (get x 1)))
