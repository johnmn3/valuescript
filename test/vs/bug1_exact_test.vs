(ns bug1-exact-test
  (:require [clojure.test :refer [deftest is testing]]))

;; User's exact Bug 1 test case
(deftest bug1-exact
  (testing "rest as local, then calling rest on another vector"
    (let [rest [1 2 3]]
      (rest [4 5 6]))))
