(ns jit-macro-env-num-pred-test
  "A macro body that calls a function of a namespace analyzed for the
   compiler's macro environment: the called fn's bare A2 number predicates
   (double? float? integer? ...) must resolve there. Regression for the
   VS-seat wall (2026-10-29): compiling eve.atom on the shipped pair
   (02c86f56) died at form 24209, 'macroexpand: Unable to resolve symbol:
   double? in this context', because eve.encoding — pulled into the macro
   environment by eve.deftype's macro support graph (eve.types ->
   eve.deftype-proto.sio -> eve.slab-io -> eve.encoding) — names a bare
   double? at eve/adapters/encoding/vs/src/eve/encoding.vs:45, and the A2
   route (vs.analyzer/num-core-name) was gated on num-ns?, which
   macro-environment analysis fails; the core-var fallback carries no
   double? there. The same file compiled clean as a program. The number
   predicates are dialect-free core vocabulary (clojure.core and cljs.core
   both carry them); num-core-name / num-full-name now serve the predicate
   family in every analysis context, a namespace's own def still winning
   via the nsc-defs-has? guard. On the pre-fix pair this file's compile
   walls at the (defmacro ...) forms' macro-time call; on the fixed pair
   it compiles and the assertions pass."
  (:require [clojure.test :refer [deftest is]]))

(defn floaty? [v] (double? v))
(defn integral? [v] (integer? v))

(defmacro at-macro-time [v]
  (if (floaty? v) :float :not-float))

(defmacro integral-at-macro-time [v]
  (if (integral? v) :int :not-int))

(deftest macro-env-double-resolves
  (is (= :float (at-macro-time 1.5)))
  (is (= :not-float (at-macro-time 1))))

(deftest macro-env-integer-resolves
  (is (= :int (integral-at-macro-time 3)))
  (is (= :not-int (integral-at-macro-time 1.5))))

(deftest program-mode-still-resolves
  (is (true? (floaty? 1.5)))
  (is (false? (floaty? 1)))
  (is (true? (integral? 3)))
  (is (false? (integral? 1.5))))
