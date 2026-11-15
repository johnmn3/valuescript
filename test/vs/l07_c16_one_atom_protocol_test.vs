(ns l07-c16-one-atom-protocol-test
  "L07 C16 -- there is one atom protocol: the builder's own vs.core/atom, reset!, swap!, add-watch, remove-watch,
   volatile!, vreset!, vswap! run the program rows' protocol, and the shadowed twins (`atom` [opts init],
   swap!-async, -swap-loop!, -swap-apply, -atom-notify!, -atom-validate!, deref-volatile, the js-obj volatile
   family) no longer exist (the deletion is the plan's source gate line; a program cannot observe it through `fn?`,
   see l07_c16_volatile_family_test.vs), a vs.core/swap! call through a wrapper answers what `swap!` answers, and
   (atom {:validator pos?} 1) keeps Clojure's refusal.

   The reader's evidence (\"Delete the shadowed defns ... so there is one atom
   protocol\"); Clojure's (atom x & options) with a map as x and one option is an IllegalArgumentException
   (VSv1's opts-first 2-arity, core.js:3645-3663@1b37d45e, is the dead port).
   The builder's volatile family has its own file (l07_c16_volatile_family_test.vs): on a builder with the shadowed
   js-obj family that file trips at vs.core/js-obj (WALLED), which would hide this file's verdicts.
   Plan: the L07 plan C16 (gap ATOM-06)."
  (:require [clojure.test :refer [deftest testing is]]))

;; a direct (vs.core/swap! a f) call in a let/fn body is rewritten to the prog row by the analyzer; through a defn
;; wrapper it reaches the vs.core defn itself
(defn pair-swap! [a f] (vs.core/swap! a f))
(defn pair-add-watch [a k f] (vs.core/add-watch a k f))

(deftest the-pair-link-swap!-is-the-rows-swap!
  (let [a (atom 0)]
    (pair-swap! a (fn [old] (do (reset! a 999) (inc old))))
    (is (= 1000 @a)))
  (testing "one notify path: a watch added through vs.core/add-watch fires on a row swap!"
    (let [a (atom 0)
          seen (atom [])]
      (pair-add-watch a :k (fn [k r o n] (swap! seen conj [:c k o n])))
      (swap! a inc)
      (is (= [[:c :k 0 1]] @seen)))))

(deftest atom-opts-first-2-arity-is-not-a-protocol
  (is (= "java.lang.IllegalArgumentException"
         (try (do (atom {:validator pos?} 1) :accepted)
              (catch :default e (:name (type e)))))))
