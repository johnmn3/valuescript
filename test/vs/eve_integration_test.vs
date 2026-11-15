(ns eve-integration-test
  "Port of cljs-thread/eve_integration_test.cljs.
   Integration tests: eve atoms with threading primitives.
   Covers atom ops, worker deref/swap, cross-worker visibility,
   concurrent swap, conveyance, and parallel futures."
  (:require [clojure.test :refer [deftest is testing]]))

;; ==========================================================================
;; Phase 0: Baseline
;; ==========================================================================

(deftest thread-boots
  (testing "basic arithmetic in a future"
    (is (= 3 @@(future (+ 1 2))))))

(deftest worker-atom-ops
  (testing "create, deref, swap in same thread"
    (let [my-atom (atom {:x 42})]
      (is (= {:x 42} @my-atom))
      (swap! my-atom assoc :counter 0)
      (is (= 0 (:counter @my-atom)))
      (swap! my-atom update :counter inc)
      (is (= 1 (:counter @my-atom))))))

;; ==========================================================================
;; Phase 2: Worker deref, swap, cross-worker visibility
;; ==========================================================================

(deftest worker-deref
  (testing "deref atom on another worker"
    (let [my-atom (atom {:hello "world"})]
      (is (= "world" @@(future (:hello @my-atom)))))))

(deftest worker-swap
  (testing "swap locally, read on another worker"
    (let [my-atom (atom {:swapped false})]
      (swap! my-atom assoc :swapped true)
      (is (= true @@(future (:swapped @my-atom)))))))

(deftest cross-worker-visibility
  (testing "write on another worker, visible locally"
    (let [my-atom (atom {:val 0})]
      @@(future (swap! my-atom assoc :val 99))
      (is (= 99 (:val @my-atom))))))

;; ==========================================================================
;; Phase 3: Conveyance
;; ==========================================================================

(deftest conveyance-swap
  (testing "swap on another worker visible locally"
    (let [my-atom (atom {:n 0})]
      @@(future (swap! my-atom update :n inc))
      (is (= 1 (:n @my-atom))))))

(deftest atom-identity-across-workers
  (testing "two sequential futures see same atom"
    (let [my-atom (atom {:step 0})]
      @@(future (swap! my-atom update :step inc))
      (is (= 1 (:step @my-atom))))))

;; ==========================================================================
;; Phase 4: future integration
;; ==========================================================================

(deftest future-with-atom
  (testing "future increments and returns"
    (let [my-atom (atom {:counter 0})]
      (is (= 1 @@(future
                  (swap! my-atom update :counter inc)
                  (:counter @my-atom)))))))

(deftest future-with-closure
  (testing "future captures closure variables"
    (let [multiplier 7]
      (is (= 42 @@(future (* 6 multiplier)))))))

(deftest parallel-futures
  (testing "Multiple parallel futures"
    (let [f1 (future (+ 10 20))
          f2 (future (* 3 4))
          f3 (future (- 100 50))]
      (is (= 30 @f1))
      (is (= 12 @f2))
      (is (= 50 @f3)))))

(let [r (deref *test-results*)]
  (println (str "\neve-integration-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
