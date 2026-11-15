(ns eve-atom-transfer-test
  "Port of cljs-thread/eve_atom_transfer_test.cljs.
   Tests if eve atoms can be transferred through the future system."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest sanity-check
  (testing "Basic arithmetic"
    (is (= 4 (+ 2 2)))))

(deftest basic-future
  (testing "Future without eve atom"
    (is (= 42 @@(future (+ 40 2))))))

(deftest eve-atom-read-via-future
  (testing "Eve atom can be passed to future and read there"
    (let [my-atom (atom {:test-value 42})]
      (is (= 42 @@(future (:test-value @my-atom)))))))

(deftest eve-atom-write-via-future
  (testing "Eve atom can be written to from another worker"
    (let [my-atom (atom {:n 0})]
      @@(future (swap! my-atom assoc :n 99))
      (is (= 99 (:n @my-atom))))))

(deftest multiple-eve-atoms
  (testing "Multiple eve atoms in single future"
    (let [atom-a (atom {:a 1})
          atom-b (atom {:b 2})]
      (is (= 3 @@(future (+ (:a @atom-a) (:b @atom-b))))))))

(let [r (deref *test-results*)]
  (println (str "\neve-atom-transfer-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
