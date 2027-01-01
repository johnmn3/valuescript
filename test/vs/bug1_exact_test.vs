(ns bug1-exact-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A local named rest shadows clojure.core/rest: the call reaches the vector. A vector called with a vector refuses the
;; key as Clojure 1.12 does (e69fe851eae); before that commit the file had no check and ended in nth's ClassCastException.
(deftest bug1-exact
  (testing "rest as local, then calling rest on another vector"
    (let [rest [1 2 3]]
      (is (= 2 (rest 1)))
      (is (thrown-with-msg? IllegalArgumentException #"Key must be integer" (rest [4 5 6]))))))
