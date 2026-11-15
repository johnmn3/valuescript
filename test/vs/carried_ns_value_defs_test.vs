(ns carried-ns-value-defs-test
  "A program that requires a compiler namespace the artifact carries (it links by name) is compiled with that
   namespace's top-level value defs in front of it: vs-wasm-leg carried_data copies each `(def …)` of the namespace's
   source, in its namespace, and the linked driver stores it before the program's first form runs. Those defs are
   analyzed in the PROGRAM's compile, where no def of their namespace is compiled, so a value def whose init names a
   member of its namespace by bare name does not resolve there. MEASURED 2026-10-31 on the shipped pair ee761ffa:
   analyzer.vs's macro-evaluator value `(def mx-cat-xf (fn [args] … (mx-err …) …))` stopped every program that
   requires vs.analyzer in stage 2 — `X 2 0 1409 Unable to resolve symbol: mx-err in this context`, rc 75
   (wasm_interop_test, toolchain/dsl-backend.vs, a three-line program). U2.5's deletion of the macro evaluator
   (533cb64da) removed it. This file compiles only while no carried value def of the namespaces below (the ones
   wasm_interop_test and the DSL parity driver require) names a bare member."
  (:require [clojure.test :refer [deftest is]]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.ir]
            [vs.jit-wasm :as jw]
            [vs.jit.runtime-abi]
            [vs.jit.wasm-builder]
            [vs.macros :as mc]
            [vs.wasm.backend]
            [vs.wasm.encode]))

(deftest a-compiler-member-runs-over-the-carried-defs
  (is (= "(a b)" (an/vs-form-to-string (jw/ir-nth (an/form-vec (rd/read-string-all "(a b)" nil)) 0)))))

(deftest the-carried-value-defs-are-stored
  (is (= false @vs.analyzer/cljs-dialect)))
