(ns hof-values-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Function values as values: comp / partial / complement of plain fns, variadic and multi-arity lambdas, and fn
;; values applied to four or more args. Each of these once either trapped raw in the closure dispatcher's
;; `unreachable` tail or did not compile (rc 77).

(defn- add1 [x] (+ x 1))
(defn- dbl [x] (* x 2))
(def ^:private inc2 (comp inc inc))

(deftest comp-of-plain-fns
  (is (= 7 ((comp inc inc) 5)))
  (is (= 11 ((comp add1 dbl) 5)))
  (is (= 8 ((comp inc inc inc) 5)))
  (is (= [3 4] (vec (map (comp inc inc) [1 2]))))
  (is (= 7 (inc2 5)))
  (is (= 7 ((comp inc +) 2 4)))
  (is (= "6" ((comp str +) 1 2 3)))
  (is (= 6 ((comp inc) 5)))
  (is (= [3 5] (into [] (comp (map inc) (filter odd?)) [1 2 3 4]))))

(deftest partial-and-complement
  (is (= 15 ((partial + 10) 5)))
  (is (= 6 ((partial + 1 2) 3)))
  (is (= 15 ((partial + 1 2 3 4) 5)))
  (is (= true ((complement odd?) 4)))
  (is (= true ((complement =) 1 2)))
  (is (= [6 4] ((juxt inc dec) 5)))
  (is (= 9 ((constantly 9) 1))))

(defn- mk-count [] (fn [& xs] (count xs)))
(defn- mk-rest [a] (fn [x & xs] (+ a x (count xs))))
(defn- mk-multi [] (fn ([x] x) ([x y] (+ x y))))
(defn- my-partial [f & args] (fn [& more] (apply f (concat args more))))

(deftest variadic-and-multi-arity-lambdas
  (let [f (fn [& xs] (count xs))]
    (is (= 2 (f 1 2))))
  (is (= 2 ((fn [& xs] (count xs)) 1 2)))
  (is (= 0 ((fn [& xs] (count xs)))))
  (is (= 2 ((mk-count) 1 2)))
  (is (= 5 ((mk-rest 1) 2 3 4)))
  (is (= 5 ((mk-multi) 2 3)))
  (is (= 2 ((mk-multi) 2)))
  (is (= [1 1] (vec (map (fn [& xs] (count xs)) [1 2]))))
  (is (= 3 (apply (fn [& xs] (count xs)) [1 2 3])))
  (is (= 15 ((my-partial + 10) 5))))

;; a declared name stays a fn def's name: `(declare f)` is `(def f nil)`, not a value def
(declare later-inc)
(defn- calls-later [x] (later-inc x))
(defn- later-inc [x] (inc x))

(deftest declared-then-defined
  (is (= 2 (calls-later 1)))
  (is (= [2 3] (vec (map later-inc [1 2])))))

(defn- call4 [g] (g 1 2 3 4))
(defn- call5 [g] (g 1 2 3 4 5))
(defn- call8 [g] (g 1 2 3 4 5 6 7 8))
(defn- sum4 [a b c d] (+ a b c d))
(defn- sum-rest [a b c & r] (+ a b c (count r)))
(defn- mk-sum4 [] (fn [a b c d] (+ a b c d)))

(deftest fn-values-with-four-or-more-args
  (is (= 10 (call4 +)))
  (is (= 15 (call5 +)))
  (is (= 36 (call8 +)))
  (is (= 10 ((mk-sum4) 1 2 3 4)))
  (is (= 10 (call4 sum4)))
  (is (= 10 (apply sum4 [1 2 3 4])))
  (is (= 9 (apply sum-rest [1 2 3 4 5 6])))
  (is (= "a012" (apply str "a" (range 3))))
  (is (= "abc" (apply str "a" ["b" "c"]))))

(deftest arity-errors-throw
  (is (thrown? Exception ((mk-multi) 1 2 3)))
  (is (thrown? Exception ((fn [a b & r] a) 1))))
