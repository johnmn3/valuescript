(ns burndown-probe-single-test
  (:require [clojure.test :refer [deftest is]]))

(deftest thread-last-single-coll-map
  (is (= [2 3 4] (vec (->> [1 2 3] (map inc))))))
