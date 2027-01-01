;; flatten and tree-seq. Every expected value is the JVM's.
(ns flatten-test
  (:require [clojure.test :refer [deftest is]]))

(def log (atom []))
(defn note [x] (swap! log conj x) x)
(defn logged [f] (reset! log []) (f) @log)

(deftest flat
  (is (= [1 2 3 nil #{4} "ab" 5 6 {:a [1]} \c] (flatten [1 [2 [3 nil #{4} "ab"] () '(5 6)] {:a [1]} \c])))
  (is (= [() () () () () () ()] [(flatten nil) (flatten 5) (flatten "abc") (flatten {:a 1}) (flatten #{1}) (flatten []) (flatten [[] [[]] ()])]))
  (is (= [false nil false] (flatten [false [nil [false]]])))
  (is (= [1 2 3 4] (flatten (list 1 (map identity [2 [3]]) (lazy-seq [4])))))
  (is (= [:a 1 :b 2] (flatten (seq {:a 1 :b 2})) (flatten (into [] (sorted-map :a 1 :b 2)))))
  (is (= (range 300) (flatten (reduce (fn [a i] [i a]) [] (range 299 -1 -1)))))
  (is (= (range 300) (flatten (reduce (fn [a i] [a i]) [] (range 300)))))
  (is (= (range 2000) (flatten (partition-all 3 (partition-all 7 (range 2000))))))
  (is (= [1 2 3 4 5] (take 5 (flatten (iterate inc 1)))))
  (is (= [1 2 7 8] (take 4 (flatten [1 [2 (iterate inc 7)] :never]))))
  (is (= 6 (reduce + (flatten [1 [2 [3]]]))))
  (is (seq? (flatten [1])))
  (is (= [3 :x] (let [s (flatten [[3] [:x]])] (count s) [(first s) (second s)]))))

(deftest trees
  (let [t [1 [2 [3]] [] [4]]]
    (is (= [t 1 [2 [3]] 2 [3] 3 [] [4] 4] (tree-seq vector? seq t)))
    (is (= [t] (tree-seq map? vals t)))
    (is (= 9 (count (tree-seq vector? seq t)))))
  (is (= [nil] (tree-seq seq? seq nil)))
  (is (= [{:k [{:v 1} {:v 2 :k [{:v 3}]}]} {:v 1} {:v 2 :k [{:v 3}]} {:v 3}] (tree-seq :k :k {:k [{:v 1} {:v 2 :k [{:v 3}]}]})))
  (is (= [5 4 3 2 1 0] (tree-seq pos? (fn [n] [(dec n)]) 5)))
  (is (= [0 1 2 3 4 5] (take 6 (tree-seq (constantly true) (fn [n] [(inc n)]) 0))))
  (is (= [2 1 0 0 1 0 0] (tree-seq pos? (fn [n] [(dec n) (dec n)]) 2)))
  (is (= 511 (count (tree-seq pos? (fn [n] (list (dec n) (dec n))) 8))))
  (is (= [1 nil] (tree-seq #{1} (fn [_] [nil]) 1))))

(deftest only-as-far-as-asked
  (is (= [] (logged #(tree-seq note (fn [x] (note [x])) :a))))
  (is (= [1] (logged #(first (tree-seq (fn [x] (note x) false) seq 1)))))
  (is (= [:b :c] (logged #(first (tree-seq (fn [x] (note :b) true) (fn [x] (note :c) [2 3]) 1))))))
