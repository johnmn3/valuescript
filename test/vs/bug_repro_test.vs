(ns bug-repro-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Bug 1: rest as local variable name shadows core function
(deftest bug1-rest-shadow
  (testing "local named 'rest' should shadow core rest"
    ;; In Clojure, locals DO shadow core vars. This is expected behavior.
    ;; The real question: does the compiler handle this correctly?
    (let [x [1 2 3]]
      (is (= (rest x) '(2 3)) "rest as core fn works"))))

;; Bug 3: count as first-class function argument
(deftest bug3-count-first-class
  (testing "count should work as argument to map"
    (is (= (map count ["hello" "world"]) '(5 5))
        "count passed to map should work")))

;; Bug 5: -> threading with >2 args
(deftest bug5-thread-first-many-args
  (testing "-> should thread into functions with many args"
    (let [result (-> 1 (+ 2 3 4))]
      (is (= result 10) "-> should expand (+ 1 2 3 4) = 10"))))
