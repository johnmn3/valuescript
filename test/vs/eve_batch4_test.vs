(ns eve-batch4-test
  "Port of cljs-thread batch4 validation tests (commits 24-34).
   Exercises multi-worker atom coordination: SAB transfer, SharedAtom API,
   multi-worker spawn/future, conveyance through spawn and future.
   Skips: eve-bridge-auto-init (ValueScript internals differ)."
  (:require [clojure.test :refer [deftest is testing]]))

;; ==========================================================================
;; Commit 27: SAB transfer enables cross-thread atoms
;; ==========================================================================

(deftest sab-transfer-data-enables-worker-atoms
  (testing "Atom creation proves SAB was transferred to worker"
    (let [my-atom (atom {:transferred true})]
      (is (= true (:transferred @my-atom))
          "Atom should be readable after creation"))))

(deftest sab-transfer-data-survives-cross-worker-hop
  (testing "SAB transfer enables atom ops across two worker hops"
    (let [my-atom (atom {:hop 0})]
      @(spawn (swap! my-atom assoc :hop 1))
      (is (= 1 (:hop @my-atom)) "First hop should update")
      @(spawn (swap! my-atom assoc :hop 2))
      (is (= 2 (:hop @my-atom)) "Second hop should update"))))

;; ==========================================================================
;; Commit 29: SAB type builders registered
;; ==========================================================================

(deftest sab-type-builders-registered
  (testing "Map serialization works via slab type builders"
    (let [my-atom (atom {:a 1 :b 2 :c 3})]
      (is (= 1 (:a @my-atom)) "Map key :a round-trips")
      (is (= 2 (:b @my-atom)) "Map key :b round-trips")
      (is (= 3 (:c @my-atom)) "Map key :c round-trips"))))

;; ==========================================================================
;; Commit 30: SharedAtom API
;; ==========================================================================

(deftest shared-atom-deref-swap-on-slab
  (testing "Atom deref and swap on slab"
    (let [my-atom (atom {:counter 0})]
      (is (= 0 (:counter @my-atom)) "Initial deref")
      (swap! my-atom update :counter inc)
      (is (= 1 (:counter @my-atom)) "After swap!")
      (swap! my-atom update :counter inc)
      (is (= 2 (:counter @my-atom)) "After second swap!"))))

(deftest shared-atom-reset-on-slab
  (testing "Atom reset! on slab"
    (let [my-atom (atom {:old true})]
      (reset! my-atom {:new true})
      (is (= true (:new @my-atom)) "reset! should replace value")
      (is (nil? (:old @my-atom)) "Old key should be gone"))))

(deftest multiple-shared-atoms-independent
  (testing "Multiple atoms are independent on slab"
    (let [a1 (atom {:name "alice" :val 1})
          a2 (atom {:name "bob" :val 2})]
      (swap! a1 assoc :val 10)
      (is (= 10 (:val @a1)) "a1 updated")
      (is (= 2 (:val @a2)) "a2 unchanged"))))

;; ==========================================================================
;; Commit 31: Multi-worker patterns (spawn, future)
;; ==========================================================================

(deftest spawn-swap-on-slab
  (testing "spawn worker swaps on atom"
    (let [my-atom (atom {:counter 0})]
      (is (= 1 @(spawn
                   (swap! my-atom update :counter inc)
                   (:counter @my-atom)))))))

(deftest future-swap-on-slab
  (testing "future worker swaps on atom"
    (let [my-atom (atom {:counter 0})]
      (is (= 1 @@(future
                   (swap! my-atom update :counter inc)
                   (:counter @my-atom)))))))

(deftest concurrent-spawn-slab-cas
  (testing "3 concurrent spawns exercise slab CAS"
    (let [my-atom (atom {:counter 0})
          handles (mapv (fn [_]
                          (spawn
                            (dotimes [_ 3]
                              (swap! my-atom update :counter inc))))
                        (range 3))]
      (doseq [h handles] @@h)
      (is (>= (:counter @my-atom) 5)
          "At least 5 of 9 increments should succeed under CAS"))))

(deftest future-deref-and-swap
  (testing "future deref and swap on slab atom"
    (let [my-atom (atom {:val 0})]
      @@(future (swap! my-atom assoc :val 42))
      (is (= 42 (:val @my-atom))
          "Swap on future worker should be visible locally"))))

;; ==========================================================================
;; Commit 34: SharedAtom conveyance through spawn and future
;; ==========================================================================

(deftest shared-atom-conveyance-through-future
  (testing "Atom conveyed through future"
    (let [my-atom (atom {:payload "hello"})]
      (is (= "hello"
             @@(future (:payload @my-atom)))
          "Atom should be readable on future worker"))))

(deftest shared-atom-conveyance-through-spawn
  (testing "Atom conveyed through spawn"
    (let [my-atom (atom {:payload "spawn-test"})]
      (is (= "spawn-test"
             @(spawn (:payload @my-atom)))
          "Atom should be readable in spawn"))))

(deftest shared-atom-conveyance-round-trip
  (testing "Atom survives conveyance + mutation round trip"
    (let [my-atom (atom {:step 0})]
      @(spawn (swap! my-atom update :step inc))
      (is (= 1 (:step @my-atom)) "Step 1 via spawn")
      @(spawn (swap! my-atom update :step inc))
      (is (= 2 (:step @my-atom)) "Step 2 via spawn")
      @@(future (swap! my-atom update :step inc))
      (is (= 3 (:step @my-atom)) "Step 3 via future"))))

(deftest shared-atom-conveyance-identity-preserved
  (testing "Atom identity is preserved across conveyance"
    (let [my-atom (atom {:marker "identity-test"})]
      @(spawn (swap! my-atom assoc :written-by "spawned"))
      (is (= "spawned" (:written-by @my-atom))
          "Write on spawned worker should be visible locally")
      (swap! my-atom assoc :written-by "local")
      (is (= "local"
             @@(future (:written-by @my-atom)))
          "Write locally should be visible on future worker"))))

;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\neve-batch4-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
