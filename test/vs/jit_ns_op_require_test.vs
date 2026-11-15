(ns jit-ns-op-require-test
  "A top-level (require ...) / (use ...) / (refer ...) form in a compiled unit is
   analyzed by the ns-op path of the compiler itself (vs.analyzer/ns-op-with-load
   and ns-op-lib-names). Those are compiler-member functions: the core sequence
   family (into, empty?, ...) trips there (vs.core/cons-cell, vs.core/is-empty —
   the member discipline in the vs.compiler-utils header). Regression for the UP1
   re-baseline board of 2026-10-28: 147 pass-to-red rows, every one a case whose
   program holds a top-level require/use/refer of a library namespace,
   compile-tripped at vs.core/cons-cell on the shipped pair while the finish
   board (2026-10-07) read them pass. The fix walks the lib names by index
   (ns-op-lib-names) and counts them (ns-op-with-load) instead of into/empty?."
  (:require [clojure.test :refer [deftest is]]))

;; a top-level require with an alias: the shape the corpus clojure.set rows hold
(require (quote [clojure.set :as st]))

(deftest top-level-require-alias-resolves
  (is (= #{1 2 3 4} (st/union #{1 2} #{3 4})))
  (is (= #{1 2} (st/intersection #{1 2 3} #{1 2 4}))))

;; a bare top-level require of a namespace by name
(require (quote clojure.string))

(deftest top-level-require-bare-resolves
  (is (= "a,b" (clojure.string/join "," ["a" "b"]))))

;; a top-level use: refers the lib publics into this namespace
(use (quote clojure.walk))

(deftest top-level-use-refers
  (is (= {:a 1} (keywordize-keys {"a" 1}))))

;; a top-level refer with :only
(refer (quote clojure.set) :only (quote [union]))

(deftest top-level-refer-only-resolves
  (is (= #{1 2 3} (union #{1 2} #{3}))))

;; a top-level require with no arguments at all (the empty-libs arm)
(require)

(deftest top-level-require-noargs-compiles
  (is (= 1 1)))
