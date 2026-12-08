;; gaps: MD-4 · constraints: MD-4
(ns net-swap-collection-test
  "RED-FIRST (MD-4, 2026-10-19): a vs.net.remote-atom swap! whose f adds a map. MEASURED with `node bin/vs run` of this
   shape on four builders: main 929194207 — the nested case throws `Blob fetch failed: 321dbd3d… -> 404` (its walk banks
   one block of a two-level map built locally, so the children were never uploaded) and the flat case answers; MD-1
   9d5c15075, MD-2 6fa684444 and MD-4 cae3974 — both cases throw `walk: not portable — a value the kernel images by
   reference …, head 9999999999999999cccccccccccccccc` (MAP_ROOT_CID: a map root the walker found unheaded). The suite's
   net_remote_atom_test swaps scalars only."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.net.coordinator :as coord]
            [vs.net.remote-atom :as ra]
            [net-wire-stand-in :as fx]))

(defn- cfg-of []
  (coord/reset-presign-cache!)
  (let [b (fx/wire-broker {:api-key "key-1"})
        store (fx/memory-store)
        fetch (fx/with-store (:fetch b) store)
        cfg {:endpoint "https://broker.example" :domain-id "d1" :atom-id "a1" :api-key "key-1" :fetch fetch
             :sleep-fn (fn [_] nil)}]
    (coord/create-atom cfg)
    cfg))

(deftest a-swap-adds-a-map
  (testing "onto a flat value"
    (let [cfg (cfg-of) h (ra/remote-atom cfg)]
      (ra/reset! h {:n 1})
      (is (= {:n 1 :a {:y 2}} (ra/swap! h assoc :a {:y 2})))
      (is (= {:n 1 :a {:y 2}} (ra/deref (ra/remote-atom cfg))) "a fresh handle reads it")))
  (testing "onto a nested value"
    (let [cfg (cfg-of) h (ra/remote-atom cfg)]
      (ra/reset! h {:s {:inner {:x 1}}})
      (is (= {:s {:inner {:x 1}} :a {:y 2}} (ra/swap! h assoc :a {:y 2})))
      (is (= {:s {:inner {:x 1}} :a {:y 2}} (ra/deref (ra/remote-atom cfg))) "a fresh handle reads it"))))
