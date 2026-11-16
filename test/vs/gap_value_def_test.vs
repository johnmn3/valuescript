;; gap_value_def_test.vs — c-speed Unit 1, Unit 0's compile-gap producer fix (vs/bench/runs-2026-11-06/u0/RESULT.md "The compile
;; gap's named cause"; PLAN.md §3 Unit 1 "Unit 0's compile-gap producer fix"). A rung test (zero? / neg? / …) in VALUE position —
;; a `let` binding of a top-level def — reached vs.wasm.backend d-emit-call-cmp's rung-test arm, which answered d-rung-test's bare
;; form where the value walk expects a [form mt] pair; d-coerce then gapped (`UNI-GAP w5-coerce #object[] -> 127`, u0/gap/mini/
;; r2_let_zero.why.log) and the whole compile linked nothing (rc 77, `V 0 0 1377 vs.jit-wasm/emit-gap`). The fix is backend.vs
;; d-emit-call-cmp's (cu/pair (d-rung-test cx node env) 0x7f), the byte emitter's jit_wasm.vs `(do (w5-emit-rung-test …) 0x7f)`.
;; Before the fix THIS FILE DOES NOT COMPILE (a gapped form walls it); after it, r2 is the boolean false and r5 is 1. MEASURED
;; (2026-11-06, the pair before Unit 1): `vs test` reads it WALLED (compile rc 77: V 8 0 1393 vs.jit-wasm/emit-gap), and so does a
;; four-form file of the ns, r2, r5 and one deftest (the V row's index counts the clojure.test prelude's forms too).
;; r2 and r5 are u0/gap/mini/r2_let_zero.vs and r5_let_pred_unused.vs verbatim (the def renamed). The controls r1 / r4 / r6 / r8
;; / r9 compiled before the fix (u0/gap/mini/summary5.log) and must still. r3 (=), r7 (<) and rc (in a vector) gapped with the
;; same summary line but are NOT in this file: that they share the cause is an inference, and one still gapping would wall the
;; two rows this file pins.
(ns gap-value-def-test
  (:require [clojure.test :refer [deftest is testing]]))

(def r2 (let [b (zero? 5)] b))         ;; u0/gap/mini/r2_let_zero.vs
(def r5 (let [b (neg? 5)] 1))          ;; u0/gap/mini/r5_let_pred_unused.vs

(def r1 (neg? 5))
(def r4 (let [b true] b))
(def r6 (let [b (inc 5)] b))
(def x8 5)
(def r8 (let [b (neg? x8)] b))
(defn g9 [] (let [b (neg? 5)] b))

(deftest a-rung-test-in-value-position-is-a-boolean
  (is (false? r2))
  (is (= "false" (str r2)) "the canonical false, not the int 0")
  (is (= "false" (pr-str r2)))
  (is (= 1 r5) "the binding is evaluated and dropped; the body's 1 is the answer"))

(deftest the-controls
  (is (false? r1))
  (is (true? r4))
  (is (= 6 r6))
  (is (false? r8))
  (is (false? (g9))))

;; THE INLINER's copy: g9b's `(let [b (neg? 5)] b)` replaces the call in hi-inlined, whose own let then binds THAT let. The
;; binding's bool provenance must follow the let's body (jit_wasm.vs w5-let-boolmark-env / w5-nilbool-kind): on the
;; 2026-11-06 relink `(hi-inlined)` read the INT 0 — box_i32 of the raw 0 — while `(g9b)` alone read false
;; (vs/bench/runs-2026-11-06/u1/reds/gap_value_def/hi.vs).
(defn g9b [] (let [b (neg? 5)] b))
(defn hi-inlined [] (let [v (g9b)] v))
(defn hi-list [] (let [v (g9b)] (list v)))
(defn hi-do [] (let [v (do (g9b))] v))
(deftest an-inlined-let-bound-boolean-is-a-boolean
  (is (false? (hi-inlined)))
  (is (= "false" (str (hi-inlined))) "the canonical false, not the int 0")
  (is (= '(false) (hi-list)))
  (is (false? (hi-do))))
