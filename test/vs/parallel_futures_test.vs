(ns parallel-futures-test
  "Port of cljs-thread/parallel_futures_repro_test.cljs.
   Tests parallel future creation and deref patterns."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest single-future-works
  (testing "single future returns correct value"
    (is (= 3 @@(future (+ 1 2))))))

(deftest two-futures-sequential-deref
  (testing "two futures, deref one at a time"
    (let [f1 (future (+ 10 20))
          f2 (future (* 3 4))]
      (is (= 30 @f1) "f1 should be 30")
      (is (= 12 @f2) "f2 should be 12"))))

(deftest three-futures-sequential-deref
  (testing "three futures, deref one at a time"
    (let [f1 (future (+ 10 20))
          f2 (future (* 3 4))
          f3 (future (- 100 50))]
      (is (= 30 @f1) "f1 should be 30")
      (is (= 12 @f2) "f2 should be 12")
      (is (= 50 @f3) "f3 should be 50"))))

(deftest sequential-single-futures
  (testing "single futures one after another (worker reuse)"
    (is (= 2 @@(future (+ 1 1))))
    (is (= 4 @@(future (+ 2 2))))
    (is (= 6 @@(future (+ 3 3))))))

(deftest futures-with-computation
  (testing "futures that do real work"
    (let [f1 (future (reduce + (range 100)))
          f2 (future (reduce + (range 50)))
          f3 (future (count (filter odd? (range 100))))]
      (is (= 4950 @f1))
      (is (= 1225 @f2))
      (is (= 50 @f3)))))

(deftest futures-with-unique-markers
  (testing "each future returns a unique tagged value"
    (let [f1 (future {:id :f1 :val (+ 10 20)})
          f2 (future {:id :f2 :val (* 3 4)})
          f3 (future {:id :f3 :val (- 100 50)})]
      (is (= :f1 (:id @f1)))
      (is (= 30 (:val @f1)))
      (is (= :f2 (:id @f2)))
      (is (= 12 (:val @f2)))
      (is (= :f3 (:id @f3)))
      (is (= 50 (:val @f3))))))

(deftest three-futures-reverse-deref
  (testing "deref in reverse order of creation"
    (let [f1 (future (+ 10 20))
          f2 (future (* 3 4))
          f3 (future (- 100 50))]
      (is (= 50 @f3))
      (is (= 12 @f2))
      (is (= 30 @f1)))))

(let [r (deref *test-results*)]
  (println (str "\nparallel-futures-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
