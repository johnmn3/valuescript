(ns jit-closure-width-test
  "NF2 - Closure capture width cap: 5+ captures (NEW-FINDING probe, INFERRED).

   The plan: w5-emit-mkclo (vs/src/vs/jit_wasm.vs:3805-3809) gaps when
   (or (< capc 0) (> capc 4) ...), so a closure capturing 5+ outer locals
   'cannot use the wasm closure path at all' -- a silent perf cliff (VSv1 had
   no cap).

   Probe mechanism (the plan's): the gaps? fixture below frames (fn [] <form>)
   for itself through the DSL backend (vs.wasm.backend/uni-module) under
   gap-mode 1, where gap! throws {:dsl-gap why} instead of the frame's own gap
   -- the same pipeline as the toolchain/dsl-backend.vs parity driver
   (read-string-all -> parse-ns-form -> vs-analyze -> vs-emit-ir-inner ->
   uni-module, catching the gap). The DSL backend's d-emit-mkclo faithfully
   ports the capc>4 gap, so (is (not (gaps? ...))) FAILS today.

   CURRENT-FRAME FINDINGS (2026-10-11, measured) -- the cliff is path-dependent,
   and one path is worse than a gap:
     - value-position 5-7 capture closures (defn-returned, let-bound) WORK on
       the current frame: ((fn [] ...) returned and called) -> 15; the existing
       suite's seven-caps (7 captures) passes. They do not take the mkclo gap
       path (wretclo frame / defn frames serve them).
     - the IMMEDIATELY-APPLIED 0-param fn literal with 5+ captures emits an
       INVALID module: (let [a 1 ... e 5] ((fn [] (+ a b c d e)))) -> wasmtime
       'type mismatch: expected f64, found i32' at load. 4 captures works (10);
       a 1-param immediately-applied 5-capture closure works (16). That shape
       is covered by jit_closure_width_invalid_test.vs (WALLED today).
   So the plan's 'unconditionally gaps to the JS arm' is wrong in both
   directions: most 5+ capture shapes work, and one shape is invalid wasm,
   not a gap."
  (:require [clojure.test :refer [deftest is testing]]))

;; -- NF2 guards (the red probe of this file moved to vs/test-xfail/jit-backend/jit_closure_width_dsl_test.vs, L12 C10) --

(deftest closure-five-captures-current-frame
  (testing "NF2 guard: value-position 5-capture closures work on the current frame today"
    (let [mk (fn [] (let [a 1 b 2 c 3 d 4 e 5] (fn [] (+ a b c d e))))]
      (is (= 15 ((mk))) "defn/let-returned 5-capture closure broke"))
    (let [f (let [a 1 b 2 c 3 d 4 e 5] (fn [] (+ a b c d e)))]
      (is (= 15 (f))) "let-bound 5-capture closure broke")))

(deftest closure-four-captures-control
  (testing "NF2 control: 4 captures (under the cap) in every position"
    (is (= 10 (let [a 1 b 2 c 3 d 4] ((fn [] (+ a b c d))))))
    (let [f (let [a 1 b 2 c 3 d 4] (fn [] (+ a b c d)))]
      (is (= 10 (f))))))
