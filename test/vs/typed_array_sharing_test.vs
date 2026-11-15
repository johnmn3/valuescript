(ns typed-array-sharing-test
  "Port of cljs-thread/typed_array_sharing_test.cljs.
   Tests the sharing/copy semantics of atom deref and swap.

   The original tested SAB-backed typed arrays in eve atoms:
   - Deref returns thread-local copies (independent buffers)
   - Mutations inside swap! are visible
   - Values survive round-trip

   ValueScript atoms store values in slab-backed persistent hashmaps.
   Typed arrays (Uint8ClampedArray, etc.) are JS objects that can't
   be stored in the slab. We test the equivalent CONCEPTS using
   regular slab-storable values (maps, vectors, numbers).

   Key invariants:
   1. Deref returns an independent snapshot — mutations via swap! from
      another thread don't affect a previously deref'd value.
   2. Mutations via swap! ARE visible in subsequent derefs.
   3. Values survive storage and retrieval."
  (:require [clojure.test :refer [deftest is testing]]))

;; ============================================================================
;; Test 1: Deref returns independent snapshots
;; ============================================================================

(deftest deref-returns-independent-snapshots
  (testing "Deref should return independent snapshots.
            Mutations via swap! should not affect previously deref'd values."
    (let [a (atom {:data [42 0 0 0 0 0 0 0 0 0]})]
      ;; Get a snapshot via deref
      (let [snap1 @a]
        ;; Mutate the atom
        (swap! a assoc :data [42 0 0 0 0 99 0 0 0 0])
        ;; Get another snapshot
        (let [snap2 @a]
          ;; snap1 should have original value
          (is (= 0 (nth (:data snap1) 5))
              "Mutation should NOT be visible in snap1 — it's an independent snapshot")
          ;; snap2 should have new value
          (is (= 99 (nth (:data snap2) 5))
              "snap2 should see the mutation"))))))

(deftest deref-snapshots-are-structurally-independent
  (testing "Each deref returns a value independent of future mutations"
    (let [a (atom {:buffer (vec (repeat 100 0))})]
      (let [val1 @a
            val2 @a]
        ;; Both should be equal
        (is (= (:buffer val1) (:buffer val2))
            "Two consecutive derefs should return equal values")
        ;; Mutate atom
        (swap! a assoc :buffer [1 2 3])
        ;; Old snapshots unaffected
        (is (= 100 (count (:buffer val1)))
            "val1 buffer count unaffected by later swap!")
        (is (= 100 (count (:buffer val2)))
            "val2 buffer count unaffected by later swap!")))))

;; ============================================================================
;; Test 2: Mutations via swap! are visible
;; ============================================================================

(deftest swap-mutations-are-visible
  (testing "Mutations made via swap! should be visible in subsequent derefs."
    (let [a (atom {:data [0 0 0 0 0 0 0 0 0 0]})]
      ;; Mutate specific indices via swap!
      (swap! a assoc :data
             (assoc (:data @a) 3 77))
      (swap! a assoc :data
             (assoc (:data @a) 7 88))

      ;; Deref and check
      (let [result (:data @a)]
        (is (= 77 (nth result 3))
            "Mutation at index 3 should be visible")
        (is (= 88 (nth result 7))
            "Mutation at index 7 should be visible")))))

(deftest swap-updates-via-update-in
  (testing "update-in mutations visible"
    (let [a (atom {:counts {:a 0 :b 0 :c 0}})]
      (swap! a update-in [:counts :a] inc)
      (swap! a update-in [:counts :b] + 5)
      (swap! a update-in [:counts :c] + 10)
      (let [counts (:counts @a)]
        (is (= 1 (:a counts)) ":a incremented")
        (is (= 5 (:b counts)) ":b += 5")
        (is (= 10 (:c counts)) ":c += 10")))))

;; ============================================================================
;; Test 3: Values survive round-trip
;; ============================================================================

(deftest values-survive-round-trip
  (testing "Values stored in atom should be retrievable with correct values."
    (let [a (atom {:arr [10 20 30 40 50]})]
      (let [result (:arr @a)]
        (is (= 10 (nth result 0)) "Value at index 0 should survive")
        (is (= 20 (nth result 1)) "Value at index 1 should survive")
        (is (= 30 (nth result 2)) "Value at index 2 should survive")
        (is (= 40 (nth result 3)) "Value at index 3 should survive")
        (is (= 50 (nth result 4)) "Value at index 4 should survive")))))

(deftest complex-values-survive-round-trip
  (testing "Complex nested values survive storage and retrieval"
    (let [a (atom {:config {:db {:host "localhost" :port 5432}
                            :cache {:ttl 300 :max-size 1000}}
                   :users [{:name "Alice" :role :admin}
                           {:name "Bob" :role :user}]
                   :counters {:requests 0 :errors 0}})]
      (let [state @a]
        (is (= "localhost" (get-in state [:config :db :host]))
            "Nested string survives")
        (is (= 5432 (get-in state [:config :db :port]))
            "Nested number survives")
        (is (= 2 (count (:users state)))
            "Vector count survives")
        (is (= "Alice" (:name (first (:users state))))
            "Nested vector element survives")
        (is (= :admin (:role (first (:users state))))
            "Nested keyword survives")))))

;; ============================================================================
;; Test 4: Cross-thread value integrity
;; ============================================================================

(deftest cross-thread-value-integrity
  (testing "Values read on a worker thread match what was written"
    (let [a (atom {:pixels [200 201 202 203]})]
      (let [result @@(future
                      (let [state @a
                            pixels (:pixels state)]
                        {:count (count pixels)
                         :first (nth pixels 0)
                         :last (nth pixels 3)}))]
        (is (= 4 (:count result)) "Count matches")
        (is (= 200 (:first result)) "First pixel matches")
        (is (= 203 (:last result)) "Last pixel matches")))))

(deftest worker-write-then-main-read
  (testing "Worker writes value, main reads correct result"
    (let [a (atom {:tiles {}})]
      @@(future
         (swap! a assoc-in [:tiles 0] [50 100 150 255]))
      (let [tile0 (get (:tiles @a) 0)]
        (is (= [50 100 150 255] tile0)
            "Tile written by worker readable on main")))))

(deftest concurrent-writers-integrity
  (testing "Multiple workers writing don't corrupt each other's data"
    (let [a (atom {:tiles {}})]
      (let [handles [(future
                       (swap! a assoc-in [:tiles 0] {:r 10 :g 11 :b 12 :a 255})
                       0)
                     (future
                       (swap! a assoc-in [:tiles 1] {:r 20 :g 21 :b 22 :a 255})
                       1)
                     (future
                       (swap! a assoc-in [:tiles 2] {:r 30 :g 31 :b 32 :a 255})
                       2)]]
        (doseq [h handles] @@h)
        (let [tiles (:tiles @a)]
          (is (= 3 (count tiles)) "3 tiles present")
          ;; Verify each tile has correct data
          (is (= 10 (:r (get tiles 0))) "Tile 0 R")
          (is (= 255 (:a (get tiles 0))) "Tile 0 A")
          (is (= 20 (:r (get tiles 1))) "Tile 1 R")
          (is (= 255 (:a (get tiles 1))) "Tile 1 A")
          (is (= 30 (:r (get tiles 2))) "Tile 2 R")
          (is (= 255 (:a (get tiles 2))) "Tile 2 A"))))))

(let [r (deref *test-results*)]
  (println (str "\ntyped-array-sharing-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
