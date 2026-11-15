(ns l07-c1-swap-cas-retry-test
  "L07 C1 -- on every `swap!` entry the deterministic lost-update shape answers VSv1's value.

   The forcing shape (no threads, no timing luck): the swap fn performs a *winning* write, (reset! a 999), between the
   swap's read of `old` and its compare-and-swap. A CAS-retry swap! loses the first CAS against the winner, re-reads
   999, re-applies f and wins with 1000; a read-apply-blind-write swap! commits the stale 1 over the winner's 999.

   VSv1: src/vs/core.js:3931-4050@1b37d45e (`swap_BANG_`: read -> f(old) -> validate -> eve.atomCAS; on a lost CAS
   re-read and re-apply) and test/kernel_atom_test.js@1b37d45e \"swap! recovers when the atom is mutated mid-swap\".
   Clojure `Atom.swap`: `for(;;)`. Entries: swap! 2/3/4 operands, 5-8 operands, the statement entries
   (the analyzer rewrites a `swap!` whose value nothing takes), `apply`, `swap-vals!`.
   Plan: the L07 plan C1 (gap ATOM-01)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest swap!-linked-deterministic-lost-update
  (testing "ATOM-01: the first CAS loses to the inner reset!, f is re-applied to 999, the atom ends at 1000"
    (let [a (atom 0)]
      (swap! a (fn [old] (do (reset! a 999) (inc old))))
      (is (= 1000 @a)
          "swap! must lose the race, re-read 999 and re-apply f -> 1000 (VSv1); a blind write commits the stale 1"))))

(deftest swap!-linked-statement-position-lost-update
  (testing "ATOM-01: the statement entries share the same compare-and-swap"
    (let [a (atom 0)]
      (do (swap! a (fn [old] (do (reset! a 999) (inc old)))) nil)
      (is (= 1000 @a)
          "statement-position swap! must also re-apply f after the lost race"))))

(deftest swap-vals!-answers-the-winning-pair
  (testing "ATOM-01: swap-vals! answers the winning attempt's [old new]"
    (let [a (atom 0)
          f (fn [old] (do (reset! a 999) (inc old)))]
      (is (= [[999 1000] 1000] [(swap-vals! a f) @a])))))

(deftest swap!-five-operands-lost-update
  (testing "ATOM-01: the five-operand entry"
    (let [a (atom 0)]
      (swap! a (fn [old x y z] (do (reset! a 999) (+ old x y z))) 1 0 0)
      (is (= 1000 @a)))))

(deftest swap!-through-apply-lost-update
  (testing "ATOM-01: swap! reached through apply"
    (let [a (atom 0)
          f (fn [old] (do (reset! a 999) (inc old)))]
      (apply swap! [a f])
      (is (= 1000 @a)))))
