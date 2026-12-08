;; gaps: JIT-03 · constraints: L12/C1 L12/C2
(ns vs.jit-backend-nested-multi-arity-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 C1/C2 (JIT-03) — a multi-arity `defn` compiles in any position a `defn` may appear.
;;
;; Plan: the L12 plan C1/C2. boot.vs e4_emit runs
;; masplit(lfhoist nd) on the root node only and recurses only into a direct IRDo child;
;; $masplit (program_runtime.vs) returns any non-NDEF root unchanged, so a multi-arity
;; defn nested under when/if/let — or inside another defn body — reaches
;; vs.jit-wasm/emit-gap and the compile dies rc 77 naming neither the defn nor the
;; containing form (C2).
;;
;; MEASURED on the landed builder (integration 49be59d30, 2026-10-13), `vs -e` leg:
;;   (when true (defn f1 ([a] 1) ([a b] 2))) [(f1 1) (f1 1 2)]  -> rc 77, "V 0 0 2865 vs.jit-wasm/emit-gap"
;;   (if true (defn f2 ...)) / (let [x 1] (defn f3 ...))        -> rc 77, same gap line
;;   (do (defn f4 ...)) [(f4 1) (f4 1 2)]                       -> [1 2], rc 0 (top-level do already recursed)
;;   (defn g ([a] (defn h ([x] 1) ([x y] 2)) ...))              -> rc 77
;; This file therefore WALLS on the landed builder (the compile gap ends the process
;; before a report) until e4_emit recurses the masplit/hoist walk through
;; if/when/do/let bodies.

(deftest multi-arity-under-when
  (testing "defn with two arities nested under when"
    (when true (defn f1 ([a] 1) ([a b] 2)))
    (is (= [1 2] [(f1 1) (f1 1 2)]))))

(deftest multi-arity-under-if
  (testing "defn with two arities nested under if"
    (if true (defn f2 ([a] 1) ([a b] 2)))
    (is (= [1 2] [(f2 1) (f2 1 2)]))))

(deftest multi-arity-under-let
  (testing "defn with two arities nested under let"
    (let [x 1] (defn f3 ([a] 1) ([a b] 2)))
    (is (= [1 2] [(f3 1) (f3 1 2)]))))

(deftest multi-arity-under-do
  (testing "defn with two arities nested under do (inside a fn body, not the top-level wrapper)"
    (is (= [1 2] (do (defn f4 ([a] 1) ([a b] 2)) [(f4 1) (f4 1 2)])))))

(deftest multi-arity-defn-inside-defn-body
  (testing "a multi-arity defn inside another defn arity body"
    (defn g ([a] (defn h ([x] 1) ([x y] 2)) [(h a) (h a a)]))
    (is (= [1 2] (g 5)))))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-nested-multi-arity-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
