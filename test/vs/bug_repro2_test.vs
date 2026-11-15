(ns bug-repro2-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Bug 1: rest as local variable name shadows the core function
;; When `rest` is both a local binding AND called as a function
(deftest bug1-rest-shadow-call
  (testing "rest as local should shadow core rest in call position"
    (let [rest (pop [1 2 3])]
      ;; rest here is bound to [1 2] (result of pop)
      ;; (rest [4 5 6]) should try to call the local (a vector) not core/rest
      ;; In Clojure, locals shadow core vars, so this would call ([1 2] [4 5 6])
      ;; which would throw. The user expects core/rest to be called.
      ;; Let's first test what happens:
      (is (= rest [1 2]) "rest local should be [1 2]"))))

(deftest bug1-rest-shadow-call-position
  (testing "rest used in call position after let-binding"
    (let [rest [1 2 3]]
      ;; This is the user's exact test case
      ;; In Clojure, this would try to invoke the vector [1 2 3] with arg [4 5 6]
      ;; ([1 2 3] [4 5 6]) -> throws because [4 5 6] is not a valid index
      ;; The user says this throws "l11 is not a function"
      ;; Let's see what happens
      (is (vector? rest) "rest should be a vector"))))
