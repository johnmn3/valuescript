(ns pkt-a6c-queues-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.PriorityQueue]
            [java.util.ArrayDeque]
            [java.util.Stack]
            [java.util.StringJoiner]
            [java.util.Comparator]))

;; UP1 A6c — PriorityQueue (the JDK's heap layout, traced by hand through siftUp / siftDown / heapify), ArrayDeque,
;; Stack, StringJoiner and Comparator under A6-CONTRACT.md. Expected values are the JDK's.

(defn inv
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b)))

(deftest priority-queue
  (let [q (i/construct "java.util.PriorityQueue")]
    (doseq [x [5 3 8 1 9 2 7]] (inv q "offer" x))
    (is (= ["[1, 3, 2, 5, 9, 8, 7]" 1 7] [(inv q "toString") (inv q "peek") (inv q "size")]))
    (is (= [1 "[2, 3, 7, 5, 9, 8]" true "[2, 3, 7, 5, 9]" 2 3 "[5, 9, 7]"]
           (vector (inv q "poll") (inv q "toString") (inv q "remove" 8) (inv q "toString") (inv q "poll") (inv q "poll")
                   (inv q "toString")))))
  (testing "the collection constructor heapifies as the JDK does"
    (is (= "[1, 3, 2, 5, 9, 8, 7]" (inv (i/construct "java.util.PriorityQueue" [5 3 8 1 9 2 7]) "toString"))))
  (testing "a comparator"
    (let [q (i/construct "java.util.PriorityQueue" 11 (fn [a b] (compare b a)))]
      (doseq [x [5 3 8 1]] (inv q "add" x))
      (is (= ["[8, 3, 5, 1]" 8] (vector (inv q "toString") (inv q "poll")))))))

(deftest deques-and-stacks
  (let [d (i/construct "java.util.ArrayDeque")]
    (is (= [nil true nil "[0, 1, 2]" 2 0 1 "java.lang.NullPointerException" 1]
           (vector (inv d "push" 1) (inv d "offerLast" 2) (inv d "addFirst" 0) (inv d "toString") (inv d "pollLast")
                   (inv d "pop") (inv d "peekFirst") (try (inv d "add" nil) (catch :default e (i/class-name-of e)))
                   (inv d "size")))))
  (let [s (i/construct "java.util.Stack")]
    (is (= ["a" "b" "b" 2 "b" "a" true "java.util.EmptyStackException" "[]"]
           (vector (inv s "push" "a") (inv s "push" "b") (inv s "peek") (inv s "search" "a") (inv s "pop") (inv s "pop")
                   (inv s "empty") (try (inv s "pop") (catch :default e (i/class-name-of e))) (inv s "toString"))))))

(deftest string-joiner
  (let [j (i/construct "java.util.StringJoiner" ", " "[" "]")]
    (is (= ["[]" "[a, b]" 6] (vector (inv j "toString") (inv (inv (inv j "add" "a") "add" "b") "toString") (inv j "length")))))
  (is (= "EMPTY" (inv (inv (i/construct "java.util.StringJoiner" "-") "setEmptyValue" "EMPTY") "toString"))))

(deftest comparators
  (is (= ["a" "bb" "ccc"] (sort (java.util.Comparator/comparing count) ["ccc" "a" "bb"])))
  (is (= [3 2 1] (sort (inv (java.util.Comparator/naturalOrder) "reversed") [1 3 2])))
  (is (= [[0 5] [1 1] [1 2]]
         (sort (inv (java.util.Comparator/comparing first) "thenComparing" (java.util.Comparator/comparing second))
               [[1 2] [0 5] [1 1]])))
  (is (= [nil 1 3] (sort (java.util.Comparator/nullsFirst (java.util.Comparator/naturalOrder)) [3 nil 1]))))
