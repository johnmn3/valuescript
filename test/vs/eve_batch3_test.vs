(ns eve-batch3-test
  "Port of cljs-thread batch3 validation tests (commits 18-23).
   Exercises worker swap, OOM resilience, concurrent CAS, relay pattern.
   Skips: wasm-mem view tests (commit 18), atom-inside-loop-on-worker."
  (:require [clojure.test :refer [deftest is testing]]))

;; ==========================================================================
;; Commit 19: OOM fix — multiple atoms without exhausting allocator
;; ==========================================================================

(deftest multiple-shared-atoms-no-oom
  (testing "Creating multiple atoms doesn't OOM"
    (dotimes [i 5]
      (let [my-atom (atom {:iteration i :data (str "test-" i)})]
        (is (= i (:iteration @my-atom))
            (str "Atom " i " should be readable"))))))

(deftest sequential-futures-return-values
  (testing "Sequential futures return computed values"
    (let [r1 @@(future (+ 0 1))
          r2 @@(future (+ 1 1))
          r3 @@(future (+ 2 1))]
      (is (= 1 r1) "First future returns 1")
      (is (= 2 r2) "Second future returns 2")
      (is (= 3 r3) "Third future returns 3"))))

;; ==========================================================================
;; Commit 22: Worker swap! — init-worker-cache!
;; ==========================================================================

(deftest swap-from-spawned-worker
  (testing "swap! works from spawned worker"
    (let [my-atom (atom {:val 0})]
      @(spawn (swap! my-atom assoc :val 42))
      (is (= 42 (:val @my-atom))
          "Spawned worker swap! should be visible locally"))))

(deftest swap-from-future-worker
  (testing "swap! works from future worker"
    (let [my-atom (atom {:val 0})]
      @@(future (swap! my-atom assoc :val 99))
      (is (= 99 (:val @my-atom))
          "Future worker swap! should be visible locally"))))

(deftest deref-after-worker-swap
  (testing "deref reflects worker swap! immediately"
    (let [my-atom (atom {:counter 0})]
      @(spawn (swap! my-atom update :counter inc))
      @(spawn (swap! my-atom update :counter inc))
      (is (= 2 (:counter @my-atom))
          "Two sequential worker swaps should both be visible"))))

(deftest map-data-round-trips-through-worker-swap
  (testing "Map data round-trips through atom swap on worker"
    (let [my-atom (atom {})]
      @(spawn (swap! my-atom merge {:name "alice" :age 30 :active true}))
      (let [result @my-atom]
        (is (= "alice" (:name result)) "String value round-trips")
        (is (= 30 (:age result)) "Integer value round-trips")
        (is (= true (:active result)) "Boolean value round-trips")))))

;; ==========================================================================
;; Commit 23: Concurrent worker swap patterns
;; ==========================================================================

(deftest concurrent-worker-swaps
  (testing "3 concurrent workers swap on same atom"
    (let [my-atom (atom {:counter 0})
          handles (mapv (fn [_]
                          (spawn
                            (dotimes [_ 3]
                              (swap! my-atom update :counter inc))))
                        (range 3))]
      (doseq [h handles] @@h)
      (is (>= (:counter @my-atom) 5)
          "At least 5 of 9 increments should succeed under CAS"))))

(deftest relay-pattern-across-workers
  (testing "Relay pattern: workers sequentially swap"
    (let [my-atom (atom {:step 0})]
      @(spawn (swap! my-atom update :step inc))
      (is (= 1 (:step @my-atom)) "Step 1")
      @@(future (swap! my-atom update :step inc))
      (is (= 2 (:step @my-atom)) "Step 2")
      @(spawn (swap! my-atom update :step inc))
      (is (= 3 (:step @my-atom)) "Step 3"))))

(deftest concurrent-futures-swap
  (testing "Concurrent futures swap on atom"
    (let [my-atom (atom {:total 0})
          handles (mapv (fn [_]
                          (future
                            (swap! my-atom update :total + 10)))
                        (range 3))]
      (doseq [h handles] @@h)
      (is (= 30 (:total @my-atom))
          "3 futures adding 10 each should total 30"))))

;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\neve-batch3-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
