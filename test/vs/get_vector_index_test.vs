(ns get-vector-index-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Pins the 2026-09-11 fix in runtime_host.vs -rop-knc-routeGet: `get` on a
;; VECTOR reads the element at an integer index. Before the fix every
;; in-bounds index answered nil, at every size and element type, because the
;; knc `get` route called knc-get — the MAP accessor — for any knc collection,
;; and -rop-installMat returns a boxed route WITHOUT calling the original, so
;; V.get's own correct vector arms were never reached. MEASURED before it:
;;   [(get [0 2 5] 2) (nth [0 2 5] 2) (contains? [0 2 5] 2)] -> [nil 5 true]
;; This is the whole (= 5 nil) / (= "Alice" nil) / (= 3 nil) cluster in
;; injest_test, injest_path_test and injest_edge_cases_test: +>'s numeric
;; step lowers to (get x n) (macros.vs path-step).

(deftest get-on-a-vector-by-index
  (testing "every in-bounds index reads its element"
    (is (= 0 (get [0 2 5] 0)))
    (is (= 2 (get [0 2 5] 1)))
    (is (= 5 (get [0 2 5] 2)))
    (is (= 30 (get [10 20 30] 2)))
    (is (= :c (get [:a :b :c] 2)))
    (is (= "b" (get ["a" "b"] 1))))
  (testing "get agrees with nth and contains? on the same vector"
    (is (= (nth [0 2 5] 2) (get [0 2 5] 2)))
    (is (= true (contains? [0 2 5] 2)))
    (is (= 5 (get (vec [0 2 5]) 2)))
    (is (= 5 (get (vector 0 2 5) 2)))
    (is (= 5 (let [v [0 2 5]] (get v 2)))))
  (testing "out of bounds is the notFound answer, not an element"
    (is (= nil (get [0 2 5] 9)))
    (is (= :nf (get [0 2 5] 9 :nf)))
    (is (= 5 (get [0 2 5] 2 :nf))))
  (testing "a nested vector is returned whole, not indexed into"
    (is (= [1 2 3] (get (get {:a {:b [1 2 3]}} :a) :b)))
    (is (= [3] (get [[1] [2] [3]] 2 nil)))
    (is (= 3 (get (get [[1] [2] [3]] 2) 0)))))

(deftest get-on-other-collections-is-unchanged
  (testing "maps still read by key, including numeric keys"
    (is (= 5 (get {:k 5} :k)))
    (is (= :b (get {0 :a 2 :b} 2)))
    (is (= nil (get {:k 5} :missing)))
    (is (= :nf (get {:k 5} :missing :nf))))
  (testing "a set answers with the member it holds"
    (is (= :a (get #{:a :b} :a)))
    (is (= nil (get #{:a :b} :z))))
  (testing "a list is not associative"
    (is (= nil (get (list 0 2 5) 2))))
  (testing "a string reads by index — its char (UP1 A1)"
    (is (= \a (get "abc" 0)))))

(deftest injest-path-threading-over-vectors
  (testing "+> and +>> index a vector"
    (is (= 5 (+> [0 2 5] 2)))
    (is (= 5 (+>> [0 2 5] 2))))
  (testing "the nested-path cases the injest suites assert"
    (is (= 3 (+> {:a {:b [1 2 3]}} :a :b 2)))
    (is (= "Alice" (+> {:users [{:name "Alice"} {:name "Bob"}]} :users 0 :name)))
    (is (= :b (+> {0 :a 2 :b} 2)))))
