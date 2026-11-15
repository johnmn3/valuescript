(ns burndown-probe-ctl-test
  (:require [clojure.test :refer [deftest is]]))

(deftest written-out-control
  (is (= ["1" "2"]
         (vec (map apply [identity identity] [["1"] ["2"]])))))
