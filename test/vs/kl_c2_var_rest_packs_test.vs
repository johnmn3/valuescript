(ns kl-c2-var-rest-packs-test
  "JIT-01 - C7: (#'r2 1 2) packs the rest through the var of a rest defn (N = F through the var)."
  (:require [clojure.test :refer [deftest is testing]]))

;; L01 kernel-layers. Constraint C7 (the rule holds through the fn's VAR: a var
;; call of a rest defn packs the rest and answers at N = F with a nil rest -
;; Clojure Var.invoke derefs and invokes the fn, so #'f and f dispatch alike).
;; Split out of kl_c2_value_paths_test.vs: `(#'r2 1 2)` trips RUN-TRIP on the
;; committed builder (no def at arity 2 named r2; the by-name dispatch trips),
;; which walls its whole file, so it lives alone. r2 is SINGLE-arity: it has no
;; private leaf for boot.vs lk_rowfill's rest rule (lk_va_leaf, which serves the
;; multi-arity names, see kl_c2_value_paths_test.vs var-call-fixed-and-rest). Fix:
;; program_runtime.vs va_varpack packs a var call of a single-arity rest defn at
;; compile time (the round-2 audit's B3).
;; Leg: linked-program on the scratch gen-1 (master plan section 5).

(defn r2 [a b & r] [:rest r])

(deftest var-call-rest-defn-packs
  (testing "C7: (#'r2 1 2) packs the rest (N = F through the var)"
    ;; Buggy today: (#'r2 1 2) trips RUN-TRIP (no def at arity 2 named r2, and
    ;; the by-name dispatch trips); (#'r2 1 2 3) answers [:rest 3] raw.
    ;; Clojure: [[:rest nil] [:rest (3)]].
    (is (= [[:rest nil] [:rest '(3)]] [(#'r2 1 2) (#'r2 1 2 3)]))
    "var call of a rest defn did not pack"))
