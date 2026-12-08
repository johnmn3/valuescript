;; gaps: JIT-03 · constraints: L12/C1
(ns vs.jit-backend-nested-defn-straight-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 round 3 (the hoist divergence): a nested defn on the STRAIGHT-LINE chain of its top-level form — below a let / do /
;; loop body, in a def's init, with no branch and no fn body between it and the form — keeps the hoist and the direct call
;; (program_runtime.vs $lf_walk's cd = 0: $def_hoist lifts it to a program def, THE LINK resolves a by-name call to it;
;; a multi-arity one is split by $masplit_deep first). The branch half of the rule is nested_defn_branch_test.vs.
;; This file is the behaviour half: every straight-line shape compiles and answers, JVM Clojure 1.12.0 (measured 2026-10-14,
;; these forms under clojure.main): the three deftests below, 7 assertions, 0 failures.
;; The path half is probe-nested-defn-direct.sh: a straight-line def is a program def (`vs compile` lists user/<name> in the
;; .names file), a var-routed one is not — the probe is red when a straight-line shape is classified as a branch (the wrong
;; classification: measured with the capturing shape, which takes the var path today).

(let [y 1] (defn st1 [a] (+ a 1)))
(let [y 1] (defn st2 ([a] :one) ([a b] :two)))
(def st-v (do (defn st3 [a] (* a 3)) 1))
(loop [i 0] (defn st4 [a] (- a 1)) (if (< i 1) (recur (inc i)) i))
(let [y 1] (let [z 2] (defn st5 [a] (+ a 2))))
(let [y 1] (defn st6 [n] (if (zero? n) 0 (inc (st6 (dec n))))))

(deftest straight-line-defns-answer-by-name
  (testing "a non-capturing defn under let / do-in-def / loop answers by name"
    (is (= 2 (st1 1)))
    (is (= [:one :two] [(st2 1) (st2 1 2)]))
    (is (= [1 9] [st-v (st3 3)]))
    (is (= 0 (st4 1)))
    (is (= 3 (st5 1)))))

(deftest straight-line-defn-recurses-by-name
  (testing "a straight-line defn calling itself"
    (is (= 3 (st6 3)))))

(deftest straight-line-defn-as-value
  (testing "the same fns passed as values"
    (is (= [2 3] (mapv st1 [1 2])))))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-nested-defn-straight-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
