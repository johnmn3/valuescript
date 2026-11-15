(ns thread-smoke-test
  "Port of eve.runner.thread-smoke to ValueScript.
   Tests future dispatch to real worker threads via postMessage."
  (:require [clojure.test :refer [deftest testing is]]))

;; ── Basic future dispatch ─────────────────────────────────────────

(deftest future-returns-scalar
  (testing "future dispatches to pool worker and returns scalar"
    (is (= 42 @@(future (+ 40 2)))
        "future should return 42")))

(deftest future-returns-string
  (testing "future returns string result"
    (is (= "hello" @@(future (str "hel" "lo")))
        "future should return concatenated string")))

(deftest future-returns-boolean
  (testing "future returns boolean"
    (is (= true @@(future (= 1 1)))
        "future should return true")))

(deftest future-returns-nil
  (testing "future returns nil"
    (is (nil? @@(future nil))
        "future should return nil")))

(deftest future-with-computation
  (testing "future computes sum 1..100"
    (is (= 5050 @@(future (reduce + (range 1 101))))
        "future should compute 5050")))

;; ── Futures with closures ─────────────────────────────────────────

(deftest future-captures-lexical-closure
  (testing "future captures closed-over variables"
    (let [base 100
          offset 5]
      (is (= 105 @@(future (+ base offset)))
          "future should see closed-over base and offset"))))

(deftest future-captures-vector
  (testing "future captures a vector from lexical scope"
    (let [data [10 20 30]]
      (is (= 30 @@(future (nth data 2)))
          "future should read nth from closed-over vector"))))

;; ── Multiple futures in parallel ──────────────────────────────────

(deftest parallel-futures
  (testing "multiple futures run concurrently"
    (let [f1 (future (reduce + (range 1000)))
          f2 (future (reduce + (range 1000)))
          f3 (future (reduce + (range 1000)))
          f4 (future (reduce + (range 1000)))]
      (is (= 499500 @f1) "f1")
      (is (= 499500 @f2) "f2")
      (is (= 499500 @f3) "f3")
      (is (= 499500 @f4) "f4"))))

(deftest mapv-futures
  (testing "mapv creates vector of futures"
    (let [futures (mapv (fn [i] (future (* i i))) (range 5))]
      (is (= 5 (count futures)) "5 futures created")
      (is (= 0 @(nth futures 0)) "0*0=0")
      (is (= 4 @(nth futures 2)) "2*2=4"))))

;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\nthread-smoke-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
