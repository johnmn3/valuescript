(ns vrc-row-read-test
  (:require [clojure.test :refer [deftest is testing]]))

;; bg unification plan 3.4 / check 5.28 (vrc-fix-2026-10-15): a value-position read of a var at registry
;; row 1 or later must answer the row's value, and the read must take the row's read mark (the C10 hold).
;; The mark leg is ledger-visible only — a program-level keeper registers its own hold by construction, so
;; no test at this level can discriminate it (the vars fix's own precedent) — and is pinned instead by
;; kernel_direct.py's c_vrc, which drives prog:lookup-value itself over the real vars + program-runtime
;; modules and counts the holds. This file pins the value leg in the suite: successive defs (successive
;; registry rows, all past the first in any program that has booted), exact reads in value position —
;; direct and through a fn — and a re-def of a later-row var seen at the next read.

(def row-zero 10)
(def row-one 20)
(def row-two 30)
(def row-three [1 2 3])

(defn read-two [] row-two)
(defn read-one [] row-one)

(deftest later-row-reads-and-redefinition
  (is (= 10 row-zero))
  (is (= 20 row-one))
  (is (= 30 row-two))
  (is (= [1 2 3] row-three))
  (is (= 30 (read-two)))
  (is (= 20 (read-one)))
  (def row-two 31)
  (is (= 31 row-two))
  (is (= 31 (read-two)))
  (def row-two :two-again)
  (is (= :two-again row-two))
  (is (= :two-again (read-two))))
