(ns l07-c15-watch-order-test
  "L07 C15 -- watches fire in insertion order at any count; add-watch under an existing key keeps that key's
   position; remove-watch then add-watch of the same key puts it last.

   VSv1 runtime.js:2148, 2158@1b37d45e and core.js:3613, 4112@1b37d45e: watches are a JS object iterated with
   for-in / Object.entries (insertion order; assignment to an existing property keeps its position; delete then
   assign appends). Clojure specifies no order (Atom.watches is a persistent map), so VSv1's order is the port's
   contract (master plan 2 rule 5: where Clojure is silent VSv1 decides). Today the watches live in a kernel map
   and fire in hash order past the array-map range.
   Plan: the L07 plan C15 (gap ATOM-05)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest watches-fire-in-insertion-order-past-the-array-map-range
  (let [a (atom 0)
        seen (atom [])
        ks [:k9 :k3 :k7 :k1 :k12 :k5 :k11 :k2 :k10 :k4 :k8 :k6]]
    (doseq [k ks] (add-watch a k (fn [k r o n] (swap! seen conj k))))
    (swap! a inc)
    (is (= [:k9 :k3 :k7 :k1 :k12 :k5 :k11 :k2 :k10 :k4 :k8 :k6] @seen))))

(deftest replacing-a-watch-keeps-its-position-removing-and-re-adding-moves-it-last
  (let [a (atom 0)
        seen (atom [])]
    (doseq [k [:k1 :k2 :k3 :k4 :k5 :k6 :k7 :k8 :k9 :k10 :k11 :k12]]
      (add-watch a k (fn [k r o n] (swap! seen conj k))))
    (add-watch a :k3 (fn [k r o n] (swap! seen conj [:again k])))
    (swap! a inc)
    (is (= [:k1 :k2 [:again :k3] :k4 :k5 :k6 :k7 :k8 :k9 :k10 :k11 :k12] @seen))
    (remove-watch a :k1)
    (add-watch a :k1 (fn [k r o n] (swap! seen conj k)))
    (reset! seen [])
    (swap! a inc)
    (is (= :k1 (peek @seen)) "a removed and re-added key fires last")))
