;; gaps: EM4-C8 · constraints: EM4/C8
(ns em4.boundary-gate-test
  "EM4 C8 — the atom-boundary gate on VS (ARCHITECTURE.md §4.0; vs/docs/
   contention-domains.md §4): a nested value read from atom A is stored into atom B, A is overwritten and its pages
   churned, and B reads back whole — through every store door the brief names: swap!, reset!, compare-and-set!, a
   store inside a watch, a store of a value built by a transient over A's, and the runtime's own atom (a def'd one).

   On the kernel (pre-flip) what keeps B whole is the hold ledger (retire.vs); after the flip it must be the store
   door's materialization, with no ledger (EM4 C8's proposal, PROPOSAL.md). The gate is pinned now so the flip is held
   to it. Spike S7 is this test's red on eve's own atoms (a pointer into A stored in B, freed by A's next write)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- nested [] {:y {:z (vec (range 20)) :y 2 :x 1} :w #{:a :b}})

(defn- churn!
  "A overwritten, then 200 more writes of fresh nested values: what A held is superseded and its pages reused"
  [a]
  (reset! a {})
  (dotimes [i 200] (swap! a assoc (mod i 7) {:junk (vec (range 20)) :i i})))

(deftest through-swap
  (let [a (atom (nested)) b (atom {})]
    (swap! b assoc :y (:y @a))
    (churn! a)
    (is (= {:y {:z (vec (range 20)) :y 2 :x 1}} @b))))

(deftest through-reset
  (let [a (atom (nested)) b (atom nil)]
    (reset! b (:y @a))
    (churn! a)
    (is (= {:z (vec (range 20)) :y 2 :x 1} @b))))

(deftest through-compare-and-set
  (let [a (atom (nested)) b (atom {})]
    (is (true? (compare-and-set! b @b (assoc @b :w (:w @a)))))
    (churn! a)
    (is (= {:w #{:a :b}} @b))))

(deftest through-a-watch
  (let [a (atom (nested)) b (atom nil)]
    (add-watch a :copy (fn [_ _ old _] (when (map? (:y old)) (reset! b (:y old)))))
    (swap! a assoc :y {:z [1 2 3] :y 9 :x 8})
    (remove-watch a :copy)
    (churn! a)
    (is (= {:z (vec (range 20)) :y 2 :x 1} @b))))

(deftest through-a-transient-built-from-the-value
  (let [a (atom (nested)) b (atom {})]
    (swap! b (fn [m] (persistent! (assoc! (transient (:y @a)) :added true))))
    (churn! a)
    (is (= {:z (vec (range 20)) :y 2 :x 1 :added true} @b))))

(def runtime-held (atom nil))
(deftest into-a-def-held-atom
  (let [a (atom (nested))]
    (reset! runtime-held (:y @a))
    (churn! a)
    (is (= {:z (vec (range 20)) :y 2 :x 1} @runtime-held))))
