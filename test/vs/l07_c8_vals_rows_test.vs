(ns l07-c8-vals-rows-test
  "L07 C8 -- `reset-vals!` answers [old new] where old is the version the write replaced: under a validator that
   writes the atom it answers [50 7]; `swap-vals!` answers the winning attempt's pair (that is C1's file).

   Clojure Atom.resetVals: `validate(newv); for(;;) { oldv = state.get(); if (compareAndSet(oldv, newv)) {
   notifyWatches; return [oldv newv] } }`. The rows are a VSv2 addition with no VSv1 twin
   (evidence-ten-readers.md:1283), so Clojure is the source.
   Plan: the L07 plan C8 (gap ATOM-01)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest reset-vals!-answers-the-version-it-replaced
  (let [a (atom 0)]
    (set-validator! a (fn [v] (if (= v 7) (reset! a 50) nil) true))
    (let [r (reset-vals! a 7)
          v @a]
      (is (= [[50 7] 7] [r v])))))

(deftest reset-vals!-plain-shape
  (let [a (atom {:a 1})
        r (reset-vals! a {:b 2})]
    (is (= [[{:a 1} {:b 2}] {:b 2}] [r @a]))))
