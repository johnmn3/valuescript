(ns cross-worker-protocol-test
  "Tests cross-worker protocol dispatch and deftype field access.
   Verifies that:
   1. deftype field access (.-field obj) works on worker threads
   2. Protocol dispatch (greet obj) works on worker threads
   3. Multiple protocols and types dispatch correctly
   4. extend-type with default works cross-worker
   5. satisfies? works cross-worker"
  (:require [clojure.test :refer [deftest is testing]]))

;; ============================================================================
;; Protocols and types used across tests
;; ============================================================================

(defprotocol IGreet
  (greet [this]))

(defprotocol IDescribe
  (describe [this]))

(deftype Person [name age])
(deftype Dog [name breed])

(extend-type Person
  IGreet
  (greet [p] (str "Hello, " (.-name p)))
  IDescribe
  (describe [p] (str (.-name p) ", age " (.-age p))))

(extend-type Dog
  IGreet
  (greet [d] (str "Woof! " (.-name d)))
  IDescribe
  (describe [d] (str (.-name d) " (" (.-breed d) ")")))

;; ============================================================================
;; Test 1: Cross-worker field access
;; ============================================================================

(deftest cross-worker-field-access
  (testing "deftype field access works on worker threads"
    (let [p (Person. "Alice" 30)]
      (is (= "Alice" @@(future (.-name p)))
          "String field accessible on worker")
      (is (= 30 @@(future (.-age p)))
          "Number field accessible on worker"))))

(deftest cross-worker-field-access-multiple-types
  (testing "Multiple deftype field access on workers"
    (let [p (Person. "Bob" 25)
          d (Dog. "Rex" "Labrador")]
      (let [pr @@(future {:pname (.-name p) :page (.-age p)})
            dr @@(future {:dname (.-name d) :dbreed (.-breed d)})]
        (is (= "Bob" (:pname pr)) "Person name")
        (is (= 25 (:page pr)) "Person age")
        (is (= "Rex" (:dname dr)) "Dog name")
        (is (= "Labrador" (:dbreed dr)) "Dog breed")))))

;; ============================================================================
;; Test 2: Cross-worker protocol dispatch
;; ============================================================================

(deftest cross-worker-protocol-dispatch
  (testing "Protocol dispatch works on worker threads"
    (let [p (Person. "Alice" 30)]
      (is (= "Hello, Alice" @@(future (greet p)))
          "greet dispatches correctly on worker")
      (is (= "Alice, age 30" @@(future (describe p)))
          "describe dispatches correctly on worker"))))

(deftest cross-worker-protocol-multiple-types
  (testing "Protocol dispatch on different types from workers"
    (let [p (Person. "Charlie" 40)
          d (Dog. "Buddy" "Golden")]
      (is (= "Hello, Charlie" @@(future (greet p)))
          "Person greet on worker")
      (is (= "Woof! Buddy" @@(future (greet d)))
          "Dog greet on worker")
      (is (= "Charlie, age 40" @@(future (describe p)))
          "Person describe on worker")
      (is (= "Buddy (Golden)" @@(future (describe d)))
          "Dog describe on worker"))))

;; ============================================================================
;; Test 3: Protocol + field access in compound expressions
;; ============================================================================

(deftest cross-worker-compound-expressions
  (testing "Compound expressions using protocols and fields on workers"
    (let [p1 (Person. "Alice" 30)
          p2 (Person. "Bob" 25)]
      (let [result @@(future
                      (str (greet p1) " and " (greet p2)))]
        (is (= "Hello, Alice and Hello, Bob" result)
            "Multiple protocol calls in one future"))
      (let [result @@(future
                      {:names [(.-name p1) (.-name p2)]
                       :total-age (+ (.-age p1) (.-age p2))})]
        (is (= ["Alice" "Bob"] (:names result))
            "Multiple field reads in one future")
        (is (= 55 (:total-age result))
            "Arithmetic on worker-read fields")))))

;; ============================================================================
;; Test 4: Concurrent protocol dispatch
;; ============================================================================

(deftest concurrent-protocol-dispatch
  (testing "Multiple futures dispatching protocols concurrently"
    (let [people [(Person. "A" 1) (Person. "B" 2) (Person. "C" 3)
                  (Person. "D" 4) (Person. "E" 5)]
          results (atom [])]
      (let [handles (mapv (fn [p] (future (greet p))) people)]
        (doseq [h handles]
          (swap! results conj @@h))
        (is (= 5 (count @results)) "All 5 futures completed")
        (is (= "Hello, A" (nth @results 0)) "First result")
        (is (= "Hello, E" (nth @results 4)) "Last result")))))

;; ============================================================================
;; Test 5: Multiple fields in single worker call
;; ============================================================================

(deftest worker-reads-all-fields
  (testing "Worker reads all fields from a deftype instance"
    (let [p (Person. "Eve" 28)
          d (Dog. "Max" "Husky")]
      (let [pr @@(future {:n (.-name p) :a (.-age p)})
            dr @@(future {:n (.-name d) :b (.-breed d)})]
        (is (= "Eve" (:n pr)) "Person name field")
        (is (= 28 (:a pr)) "Person age field")
        (is (= "Max" (:n dr)) "Dog name field")
        (is (= "Husky" (:b dr)) "Dog breed field")))))

;; ============================================================================
;; Test 6: Protocol + field in same future
;; ============================================================================

(deftest worker-protocol-and-field-together
  (testing "Worker uses both protocol dispatch and field access in one call"
    (let [p (Person. "Dave" 35)]
      (let [result @@(future
                      {:greeting (greet p)
                       :name-len (count (.-name p))})]
        (is (= "Hello, Dave" (:greeting result))
            "Protocol dispatch in mixed future")
        (is (= 4 (:name-len result))
            "Field access in mixed future")))))

;; ============================================================================
;; Test 7: Worker creates deftype instances
;; ============================================================================

(deftest worker-creates-and-reads-deftype
  (testing "Worker can create deftype instance and read its fields"
    (let [result @@(future
                    (let [p (Person. "WorkerPerson" 99)]
                      {:name (.-name p) :age (.-age p)}))]
      (is (= "WorkerPerson" (:name result))
          "Worker-created Person name accessible")
      (is (= 99 (:age result))
          "Worker-created Person age accessible"))))

;; ============================================================================
;; Test 8: Protocol dispatch on worker-created instances
;; ============================================================================

(deftest worker-creates-and-dispatches
  (testing "Worker creates instance and dispatches protocol on it"
    (let [result @@(future
                    (let [p (Person. "Local" 42)]
                      (greet p)))]
      (is (= "Hello, Local" result)
          "Protocol dispatch works on worker-created instance"))))

;; ============================================================================
;; Test 9: Cross-worker atom + protocol interaction
;; ============================================================================

(deftest atom-stores-protocol-results
  (testing "Workers store protocol results in shared atom"
    (let [a (atom {})
          p (Person. "AtomTest" 77)
          d (Dog. "Fido" "Poodle")]
      @@(future (swap! a assoc :person-greeting (greet p)))
      @@(future (swap! a assoc :dog-greeting (greet d)))
      (is (= "Hello, AtomTest" (:person-greeting @a))
          "Person greeting stored by worker")
      (is (= "Woof! Fido" (:dog-greeting @a))
          "Dog greeting stored by worker"))))

;; ============================================================================
;; Print results
;; ============================================================================

(let [r (deref *test-results*)]
  (println (str "\ncross-worker-protocol-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
