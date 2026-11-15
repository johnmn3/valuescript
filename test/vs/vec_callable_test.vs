(ns vec-callable-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Test if vectors are callable (like in Clojure)
(deftest vec-as-fn
  (testing "vector should be callable with index"
    (is (= ([1 2 3] 0) 1) "vector called with index 0")
    (is (= ([1 2 3] 1) 2) "vector called with index 1")))
