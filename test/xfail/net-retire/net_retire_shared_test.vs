;; gaps: MD-4 · constraints: MD-4
(ns net-retire-shared-test
  "RED-FIRST (MD-4, 2026-10-19): vs.net.remote-atom retires a block its new value still reaches. A block shared by two
   positions — the old value's :a and the inside of :s — is walked as old when :a is dropped (walks-of stops the old walk
   only at keys the NEW walk visited, and the new walk does not descend :s, a subtree the store already holds), so it is
   retired while :s :inner names it; the broker's collection (eve's doc/network-atoms/WIRE.md §2) deletes retired
   blobs. MEASURED on cae3974: `PROBE same-handle: shared key retired? true`. eve.net's swap counts references and keeps
   it (eve's test/eve/net/pruned_swap_test.cljc, swap-replacing-one-subtree-retires-exactly-its-blocks)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.net.coordinator :as coord]
            [vs.net.remote-atom :as ra]
            [vs.net.walk :as walk]
            [net-wire-stand-in :as fx]))

(defn- setup []
  (coord/reset-presign-cache!)
  (let [b (fx/wire-broker {:api-key "key-1"})
        store (fx/memory-store)
        fetch (fx/with-store (:fetch b) store)
        cfg {:endpoint "https://broker.example" :domain-id "d1" :atom-id "a1" :api-key "key-1" :fetch fetch
             :sleep-fn (fn [_] nil)}]
    (coord/create-atom cfg)
    [cfg (:state b)]))

(defn- retired-at [state epoch]
  (set (map second (filter (fn [[e _]] (= e epoch)) (get-in (deref state) [:atoms "a1" :retired])))))

(deftest a-shared-block-the-new-value-reaches-is-not-retired
  (let [[cfg state] (setup)
        a (ra/remote-atom cfg)
        shared {:x 1}
        k (walk/value-key shared)]
    (ra/reset! a {:a shared :s {:inner shared}})
    (ra/swap! a dissoc :a)
    (is (= {:s {:inner {:x 1}}} (ra/deref a)))
    (is (not (contains? (retired-at state 2) k)) "the block :s :inner still names is not retired")))
