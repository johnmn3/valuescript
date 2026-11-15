(ns eve-mini-test
  "Port of cljs-thread/eve_mini_test.cljs.
   Minimal tests: atom basics, future, cross-thread future."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest atom-basic
  (testing "create and deref"
    (let [my-atom (atom {:name "eve"})]
      (is (= {:name "eve"} @my-atom)))))

(deftest future-basic
  (testing "future works"
    (is (= 300 @@(future (+ 100 200))))))

(deftest future-with-closure
  (testing "future captures closure"
    (let [x 10 y 32]
      (is (= 42 @@(future (+ x y)))))))

(let [r (deref *test-results*)]
  (println (str "\neve-mini-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
