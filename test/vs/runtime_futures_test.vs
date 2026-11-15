(ns runtime-futures-test
  "Tests for futures combined with sleep and shared atoms.
   Requires full vs environment with worker thread pool."
  (:require [clojure.test :refer [deftest is testing]]))


;; ============================================================================
;;
;;  SECTION 1: Future + sleep
;;
;; ============================================================================

(deftest future-with-sleep
  (testing "future that sleeps then returns a value"
    (let [result @@(future
                    @(sleep 10)
                    :done)]
      (is (= :done result) "future body should complete after sleep"))))

(deftest sleep-then-future
  (testing "sleep on main thread, then dispatch a future"
    @(sleep 10)
    (let [result @@(future (+ 100 200))]
      (is (= 300 result)))))


;; ============================================================================
;;
;;  SECTION 2: Future + shared atom
;;
;; ============================================================================

(deftest future-atom-assoc
  (testing "future assocs into a shared atom"
    (let [a (atom {:count 0})]
      @@(future (swap! a assoc :count 10))
      (is (= 10 (:count @a))))))

(deftest parallel-futures-atom-inc
  (testing "multiple futures incrementing a shared atom"
    (let [a (atom {:count 0})
          futures (mapv (fn [_] (future (swap! a update :count inc)))
                        (range 10))]
      (doseq [f futures] @@f)
      (is (= 10 (:count @a)) "10 futures should each inc once"))))

(deftest parallel-futures-with-sleep
  (testing "multiple futures sleeping concurrently"
    (let [start  (System/currentTimeMillis)
          f1     (future @(sleep 50) :a)
          f2     (future @(sleep 50) :b)
          f3     (future @(sleep 50) :c)
          results #{@f1 @f2 @f3}
          elapsed (- (System/currentTimeMillis) start)]
      (is (= #{:a :b :c} results) "all futures should complete")
      ;; They ran in parallel, so total time should be ~50ms, not 150ms.
      (is (< elapsed 500) "parallel futures should overlap"))))


;; ============================================================================
;;
;;  SECTION 3: Future + computation
;;
;; ============================================================================

(deftest future-heavy-computation
  (testing "future running a reduce on a large range"
    (let [result @@(future (reduce + (range 10000)))]
      (is (= 49995000 result)))))

(deftest fan-out-fan-in
  (testing "dispatch 5 futures, collect results"
    (let [inputs  [10 20 30 40 50]
          handles (mapv (fn [x] (future (* x x))) inputs)
          results (mapv deref handles)]
      (is (= [100 400 900 1600 2500] results)))))


;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\nruntime-futures-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
