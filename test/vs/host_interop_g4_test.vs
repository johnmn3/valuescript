(ns host-interop-g4-test
  "HI-G4-02 wasm-ffi-is-the-replacement-path — PASS-today (inherent).

  (js* ...) is gone (HI-G4-01, in hi_repl_refusals_test.vs): JS source cannot
  inline into a wasm module. The sanctioned foreign-code path is the wasm: FFI
  (:require-wasm), which links wasm modules — explicitly NOT host interop.

  This pins the replacement: a foreign module's exported (i32,i32)->i32 add,
  linked via :require-wasm, answers 42 for (20, 22)."
  (:require [clojure.test :refer [deftest is testing]])
  (:require-wasm [fixture.math :as m
                  :from "wasm/vectors/math.wasm"
                  :bind {m.add [i32 i32 -> i32]}]))

(deftest hi-g4-02-wasm-ffi-is-the-replacement-path
  (testing "the wasm: FFI links a foreign module (not JS)"
    (is (= 42 (m/add 20 22)))))
