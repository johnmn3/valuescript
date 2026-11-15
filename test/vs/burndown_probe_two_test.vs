(ns burndown-probe-two-test
  (:require [clojure.test :refer [deftest is]]))

(deftest thread-last-two-coll-map
  (is (= ["1" "2"]
         (vec (->> [["1"] ["2"]] (map apply [identity identity]))))))
