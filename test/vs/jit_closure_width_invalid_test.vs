(ns jit-closure-width-invalid-test
  "NF2b - Immediately-applied 0-param closure with 5+ captures emits an INVALID module.

   Found while implementing the NF2 probe (2026-10-11). This is WORSE than the
   plan's 'gaps to the JS arm' cliff: the module links (vs compile rc 0) but
   wasmtime refuses it at load -- 'Invalid input WebAssembly code: type
   mismatch: expected f64, found i32' -- so the program cannot run at all.

   Shape: a 0-PARAM fn literal in call-head position, immediately applied,
   capturing 5 or more outer locals:
     (let [a 1 b 2 c 3 d 4 e 5] ((fn [] (+ a b c d e))))
   Adjacent shapes that WORK today (regression guards in
   jit_closure_width_test.vs and below):
     - 4 captures immediately applied -> 10
     - 5 captures with 1+ params immediately applied -> 16
     - 5-7 captures in value position (defn-returned, let-bound) -> 15 / 37

   This file is WALLED today (wasmtime translation error at run). It PASSES
   when the 0-param immediate-application path handles 5+ captures."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest immediate-zero-param-five-capture-closure
  (testing "NF2b: ((fn [] ...) ) with 5 captures evaluates"
    (is (= 15 (let [a 1 b 2 c 3 d 4 e 5] ((fn [] (+ a b c d e))))))
    "immediately-applied 0-param 5-capture closure"))

(deftest immediate-zero-param-six-capture-closure
  (testing "NF2b: ((fn [] ...) ) with 6 captures evaluates"
    (is (= 21 (let [a 1 b 2 c 3 d 4 e 5 f 6] ((fn [] (+ a b c d e f))))))
    "immediately-applied 0-param 6-capture closure"))
