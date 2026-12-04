(ns l07-c7-compare-and-set-test
  "L07 C7 -- `compare-and-set!` is one compare-and-swap against the version it compared: with a validator that
   writes the atom during validation, (compare-and-set! a 0 7) answers false and the atom holds the validator's 50.

   Clojure Atom.compareAndSet: `validate(newv); state.compareAndSet(oldv, newv)` -- the validator's write moved the
   state, so the CAS fails. VSv1's slab path has the same hole (runtime.js:4724-4741@1b37d45e re-derefs after the
   validator); the atom's name is the contract and Clojure is the tie-break (master plan 2 rule 5). The compare is
   IDENTITY, as Clojure's (`AtomicReference.compareAndSet`; compare-and-set!'s docstring: \"identical to oldval\"):
   D75 (E12) moved it into the kernel CAS (core.vs prog-h-state-cas-once, rt-atom-cas-id!). This file said \"by value\"
   (VSv1 `_equals`) until 2026-12-04, when its equal-but-rebuilt case read false against the shipped identity compare.
   Plan: the L07 plan C7 (gap ATOM-01, the re-check's residue 5)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest compare-and-set!-is-one-compare-and-swap
  (let [a (atom 0)]
    (set-validator! a (fn [v] (if (= v 7) (reset! a 50) nil) true))
    (let [r (compare-and-set! a 0 7)
          v @a]
      (is (= [false 50] [r v])))))

(deftest compare-and-set!-compares-by-identity
  (testing "the value the atom holds compares identical"
    (let [v (vector 1 2)
          a (atom v)
          r (compare-and-set! a v :x)]
      (is (= [true :x] [r @a]))))
  (testing "a separately built equal vector is not identical: the CAS loses and writes nothing"
    (let [a (atom (vector 1 2))
          r (compare-and-set! a (vector 1 2) :x)]
      (is (= [false [1 2]] [r @a]))))
  (testing "the plain shapes"
    (let [a (atom 1)
          r1 (compare-and-set! a 2 3)
          v1 @a
          r2 (compare-and-set! a 1 2)
          v2 @a]
      (is (= [false 1 true 2] [r1 v1 r2 v2])))))
