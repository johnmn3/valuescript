(ns jit-missing-emit-test
  "M1-M3 - JIT emission coverage holes (MISSING x3) -- CONFORMANCE.

   The gap doc counts 3 missing JIT gaps but names none. The plan INFERRED
   M1-M3 from the emitter's own emit-gap DISPOSITION comments:
     M1 (var +)       <- emit-wat-var-ref  (vs/src/vs/jit_wasm.vs:531) unconditional emit-gap
     M2 '(1 2 3)      <- emit-wat-quote    (vs/src/vs/jit_wasm.vs:539) unconditional emit-gap
     M3 #\"\\\\d+\"   <- literal emitter :else (vs/src/vs/jit_wasm.vs:4038) gaps regex/bigint
   The plan predicted each FAILS today (gap-mode-1 {:dsl-gap} throw).

   UNEXPECTED PASS -- INVESTIGATION (2026-10-11): all three forms compile and
   run CORRECTLY on the current frame. The plan read the STALE emit-ir-node
   dispatch entries; the LIVE value-position arms in w5-emit-typed handle them:
     - (var +) / ((var +) 1 2): the w5-emit-typed IRVarRef arm emits the var
       object; verified: vs compile rc 0 (V rows emitted, linked), vs run
       answers 3 for ((var +) 1 2) and prints #'clojure.core/+ for (var +).
     - '(1 2 3) / '(a b (c)): the w5-emit-typed IRQuote arm reconstructs the
       data; vs run answers (1 2 3).
     - #\"a+\": regex literals emit; (defn r [] #\"a+\") answers #\"a+\" and
       (= #\"a+\" #\"a+\") answers false (identity semantics, matching the
       2026-10-07 regex-key ruling banked in composite_key_test.vs).
   The emit-wat-var-ref / emit-wat-quote dispatch entries stay gaps only for
   the old top-level/recursed positions (their comments say so: 'The
   VALUE-position arm lives in w5-emit-typed').

   These tests therefore assert the CURRENT-frame conformance: the forms emit
   and evaluate correctly. If the emitter ever regresses to gapping them, this
   file WALLS at compile (rc 77) -- loud, never a silent pass.

   CAVEAT on the plan's gap-mode-1 mechanism: vs.wasm.backend's d-emit-typed-node
   still gaps IRVarRef/IRQuote claiming '(the current frame gaps)' -- a stale
   claim (the current frame does not gap). A plan-literal M1/M2 test through
   the DSL backend would fail for the WRONG reason (DSL port lag, not emitter
   capability), so these tests target the actual emitter instead."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest jit-emits-var-ref
  (testing "M1 (INFERRED): (var +) emits -- the var object materializes and invokes"
    (is (= 3 ((var +) 1 2)) "var value did not invoke as +"))
  (testing "M1b: (var +) as a passed value"
    (let [v (var +)]
      (is (= 7 (v 3 4)) "var value did not survive a let binding"))))

(deftest jit-emits-quote
  (testing "M2 (INFERRED): quoted data emits"
    (is (= '(1 2 3) '(1 2 3)) "quoted list mismatch")
    (is (= '(a b (c)) (quote (a b (c)))) "nested quoted data mismatch"))
  (testing "M2b: quote inside a fn body"
    (let [q (fn [] '(1 2 3))]
      (is (= '(1 2 3) (q)) "quoted data from a fn body mismatch"))))

(deftest jit-emits-regex-literal
  (testing "M3 (INFERRED): regex literals emit (same :else arm covers bigint literals)"
    (let [r (fn [] #"a+")
          x (r)]
      ;; the literal materializes a regex object each evaluation (identity
      ;; semantics: two literals are never =); the same object is = to itself.
      (is (= x x) "regex object not = to itself")
      (is (false? (= (r) (r))) "two regex literals compared equal")
      (is (false? (= #"a+" #"a+")) "regex compares by identity (2026-10-07 ruling)"))))
