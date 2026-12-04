;; binding_holds_shape_proof.vs — the program binding_holds_emit.py compiles to exercise the CALL-SHAPE scalar exclusion under
;; `compile pair` (L04 MF1 round 3, the round-2b audit's M-2 / N8). The exclusion reads a callee as the CORE's own only in a
;; language namespace — the ns form's `{:vs/lang true}` marker, as vs.jit-wasm's own — where `+` / `inc` / `*` are the raw core
;; operations; in a user namespace they are Clojure's checked operations and nothing is excluded by shape (binding_holds_proof.vs).
;; The namespace is `vs.hold-shape` — a language-PREFIXED name that carries the marker as every language namespace does (round 4, the
;; round-3 audit's N4: round 3 named it `hold-shape` with the marker "by design" and allow-listed it in check-lang-marker; a language
;; name needs neither). A language namespace's ns form has no host-call frame, so the fn modules start one index earlier (EXPECT).
(ns vs.hold-shape {:vs/lang true})

;; a loop whose counter is a literal fed by `inc`: scalar-only, neither held at the init nor at the recur
(defn shape-loop [m]
  (loop [i 0]
    (if (< i 3) (recur (inc i)) (get m i))))

;; a number by shape (arithmetic over host operands) typed raw: neither held nor released
(defn shape-num [m]
  (let [s (+ (get m 0) (get m 1))]
    (get m s)))

;; a UNARY + and a UNARY * are the identity — Clojure's `(+ x)` and `(* x)` are x itself, an offset that may lie in an adopted
;; page — so both are held like any value (the audit's N8: `(* x)` had been classed a scalar)
(defn shape-id [m]
  (let [u (+ (get m 0))
        v (* (get m 1))]
    (get u v)))

;; a value no shape excludes: held
(defn shape-get [m]
  (let [x (get m 0)]
    (get x 1)))
