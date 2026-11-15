(ns async-primitives-test
  "Port of cljs-thread/async_primitives_test.cljs.
   Validates async dispatch patterns, nested futures, and concurrent
   non-interference using futures (ValueScript's real worker threads).

   Original used named workers (:db, :core, worker IDs). Translated to
   future dispatch since ValueScript doesn't have named persistent workers yet."
  (:require [clojure.test :refer [deftest is testing]]))

;; ==========================================================================
;; Basic dispatch
;; ==========================================================================

(deftest future-returns-value
  (testing "A future can compute and return a value"
    (let [result @@(future (+ 10 20 30))]
      (is (= 60 result) "Future should return computed value"))))

(deftest future-can-access-closure
  (testing "A future can access closed-over values from parent"
    (let [my-val 42
          result @@(future my-val)]
      (is (= 42 result) "Future should see closed-over value"))))

;; ==========================================================================
;; Callback registry pattern via shared atom
;; ==========================================================================

(deftest callback-registry-via-atom
  (testing "Callback registry pattern: register, deliver, read via shared atom"
    (let [registry (atom {})]
      ;; Register a pending slot
      (swap! registry assoc "req-123" {:pending true})
      (is (= true (:pending (get @registry "req-123")))
          "Should start as pending")
      ;; Deliver result (simulating callback invocation)
      (swap! registry assoc "req-123" {:pending false :value 42})
      (let [cb (get @registry "req-123")]
        (is (= false (:pending cb)) "Should no longer be pending")
        (is (= 42 (:value cb)) "Should have delivered value")))))

(deftest async-round-trip-via-atom
  (testing "Future computes result, delivers to shared atom"
    (let [registry (atom {})]
      (swap! registry assoc "req-1" {:pending true})
      ;; Future computes and writes result
      @@(future
         (swap! registry assoc "req-1" {:pending false :value (* 6 7)}))
      (let [cb (get @registry "req-1")]
        (is (= false (:pending cb)) "Should be delivered")
        (is (= 42 (:value cb)) "Async round-trip should deliver 42")))))

;; ==========================================================================
;; Nested dispatch (A -> B -> C pattern)
;; ==========================================================================

(deftest nested-future-dispatch
  (testing "Nested futures: outer dispatches to inner, collects result"
    (let [result @@(future
                    (let [from-b (+ 10 20 30)]
                      @@(future (* from-b 2))))]
      (is (= 120 result) "Nested dispatch: (10+20+30)*2 = 120"))))

(deftest nested-async-three-levels
  (testing "Three levels: A -> B -> C -> result"
    (let [result @@(future
                    (let [from-c @@(future (+ 10 20 30))]
                      (* from-c 2)))]
      (is (= 120 result) "A->B->C: (10+20+30)*2 = 120"))))

(deftest deeply-nested-futures
  (testing "Three levels of future nesting (pure chain)"
    (let [result @@(future
                    @@(future
                      @@(future
                        (+ 1 2 3 4 5))))]
      (is (= 15 result) "Three-deep future nesting should work"))))

;; ==========================================================================
;; Concurrent non-interference
;; ==========================================================================

(deftest multiple-concurrent-non-interfering
  (testing "Multiple concurrent futures don't interfere with each other"
    (let [result-atom (atom {})
          f1 (future
               (let [v (* 3 7)]
                 (swap! result-atom assoc :first v)
                 v))
          f2 (future
               (let [v (* 5 11)]
                 (swap! result-atom assoc :second v)
                 v))]
      (is (= 21 @f1) "First future returns 21")
      (is (= 55 @f2) "Second future returns 55")
      (is (= 21 (:first @result-atom)) "First result in atom")
      (is (= 55 (:second @result-atom)) "Second result in atom"))))

(deftest concurrent-atom-callbacks
  (testing "Five futures delivering to shared atom concurrently"
    (let [registry (atom {})]
      ;; Launch futures that each deliver i*i
      (let [handles (mapv (fn [i]
                            (future
                              (swap! registry assoc i (* i i))
                              i))
                          (range 5))]
        ;; Wait for all
        (doseq [h handles] @@h)
        ;; Verify all delivered correctly
        (doseq [i (range 5)]
          (is (= (* i i) (get @registry i))
              (str "Callback " i " should have " (* i i))))))))

;; ==========================================================================
;; Error propagation
;; ==========================================================================

(deftest future-error-propagation
  (testing "Errors in futures propagate to caller on deref"
    (let [result (try
                   @@(future (throw (ex-info "boom" {:code 42})))
                   (catch Exception e
                     :caught))]
      (is (= :caught result) "Should catch error from future"))))

;; ==========================================================================
;; Complex patterns
;; ==========================================================================

(deftest fan-out-fan-in
  (testing "Fan-out to multiple workers, fan-in to collect results"
    (let [inputs [10 20 30 40 50]
          handles (mapv (fn [x] (future (* x x))) inputs)
          results (atom [])]
      (doseq [h handles] (swap! results conj @@h))
      (is (= [100 400 900 1600 2500] @results)
          "Fan-out/fan-in should collect squared values"))))

(deftest future-with-shared-state-coordination
  (testing "Multiple futures coordinate through shared atom"
    (let [counter (atom 0)
          done (atom #{})
          handles (mapv (fn [i]
                          (future
                            (swap! counter inc)
                            (swap! done conj i)
                            i))
                        (range 5))]
      (doseq [h handles] @@h)
      (is (= 5 @counter) "Counter should be 5 after 5 futures")
      (is (= #{0 1 2 3 4} @done) "All worker ids should be in done set"))))

(deftest pipeline-pattern
  (testing "Pipeline: result of one future feeds into the next"
    (let [step1 @@(future (+ 10 20))      ;; 30
          step2 @@(future (* step1 2))     ;; 60
          step3 @@(future (- step2 15))]   ;; 45
      (is (= 30 step1))
      (is (= 60 step2))
      (is (= 45 step3)))))

(let [r (deref *test-results*)]
  (println (str "\nasync-primitives-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
