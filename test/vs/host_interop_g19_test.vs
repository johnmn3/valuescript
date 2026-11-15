(ns host-interop-g19-test
  "HI-G19-02 dotdot-expansion-semantics on the AOT path — PASS-today.

  The .. macro gap was REPL-path-only and is fixed (the REPL path's pins, HI-G19-01/02,
  are hi_repl_methods_test.vs hi-c4-dotdot-on-the-repl-path, L15 C4). The AOT analyzer expands .. to nested interop
  calls (Clojure's expansion: a list step (m a ...) -> (.m acc a ...), a symbol
  step m -> (.m acc)), and they run. This pins the AOT path."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g19-02-dotdot-expansion-semantics-aot
  (testing "list steps expand to nested interop calls"
    (is (= "a" (.. "ABC" (toLowerCase) (substring 0 1)))))
  (testing "symbol steps expand to zero-arg interop calls"
    (is (= "xyz" (let [s "XYZ"] (.. s toLowerCase))))))
