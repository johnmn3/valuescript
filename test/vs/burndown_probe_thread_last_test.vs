(ns burndown-probe-thread-last-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Register item 5 probe (burndown-bucket-b, Oct 23 2026).
;; Real-libs report §8: (->> [["1"] ["2"]] (map apply [identity identity]))
;; throws NullPointerException at compile/run, while the written-out form
;; (map apply [identity identity] [["1"] ["2"]]) answers ("1" "2").

(deftest written-out-control
  (is (= ["1" "2"]
         (vec (map apply [identity identity] [["1"] ["2"]])))))

(deftest thread-last-single-coll-map
  (is (= [2 3 4] (vec (->> [1 2 3] (map inc))))))

(deftest thread-last-two-coll-map
  (is (= ["1" "2"]
         (vec (->> [["1"] ["2"]] (map apply [identity identity]))))))
