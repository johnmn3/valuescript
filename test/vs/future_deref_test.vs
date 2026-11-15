(ns future-deref-test
  "Tests deref semantics on futures — VFuture + async await."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest deref-future-int
  (testing "deref future returning integer"
    (is (= 42 @@(future 42)))))

(deftest deref-future-string
  (testing "deref future returning string"
    (is (= "hello" @@(future "hello")))))

(deftest deref-future-keyword
  (testing "deref future returning keyword"
    (is (= :ok @@(future :ok)))))

(deftest deref-future-with-let
  (testing "future body can use let"
    (is (= 15 @@(future (let [a 5 b 10] (+ a b)))))))

(deftest deref-future-with-if
  (testing "future body can use if"
    (is (= :yes @@(future (if (> 3 2) :yes :no))))))

(deftest deref-future-nil
  (testing "future returning nil"
    (is (nil? @@(future nil)))))

(deftest deref-future-reduce
  (testing "future with reduce"
    (is (= 5050 @@(future (reduce + (range 1 101)))))))

(deftest deref-future-closure
  (testing "future captures lexical closure"
    (let [x 100 y 5]
      (is (= 105 @@(future (+ x y)))))))

(let [r (deref *test-results*)]
  (println (str "\nfuture-deref-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
