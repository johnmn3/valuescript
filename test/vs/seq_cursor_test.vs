;; seq_cursor_test.vs — P5 seq-loop-cursor (2026-12-03, GEOMEAN-LEVERS §4.2 P5): a loop that walks (seq X) by hand
;; through `if`/`when`, `first` and `next` runs over an index while X is a vector (analyzer.vs sc-loop-site). Every
;; answer is the loop as written; X that is no vector, and every loop that reads its seq any other way, runs as written.
(ns seq-cursor-test
  (:require [clojure.test :refer [deftest is]]))

(defn walk-sum [v] (loop [s (seq v) a 0] (if s (recur (next s) (+ a (first s))) a)))
(defn walk-when [v] (loop [s (seq v) out []] (if s (recur (next s) (conj out (inc (first s)))) out)))
(defn walk-2nd [k v] (loop [acc k s (seq v)] (if s (recur (+ acc (* 2 (first s))) (next s)) acc)))
(defn walk-let [v] (loop [s (seq v) a 0] (if s (let [x (first s) y (* x x)] (recur (next s) (+ a y))) a)))
(defn walk-cond [v] (loop [s (seq v) n 0] (cond (nil? (first s)) n :else (recur (next s) (inc n)))))
(defn walk-bare [v] (loop [s (seq v) a []] (if s (recur (next s) (conj a (count s))) a)))
(defn walk-rest [v] (loop [s (seq v) a 0] (if s (recur (seq (rest s)) (+ a (first s))) a)))
(defn walk-nested [vs] (loop [k 0 acc 0] (if (< k (count vs)) (recur (inc k) (loop [s (seq (nth vs k)) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn walk-once [c v] (loop [s (seq (do (swap! c inc) v)) a 0] (if s (recur (next s) (+ a (first s))) a)))
(defn walk-side [v] (let [out (atom [])] (loop [s (seq v)] (when s (swap! out conj (first s)) (recur (next s)))) @out))

(deftest a-vector-walks-by-index
  (is (= 15 (walk-sum [1 2 3 4 5])))
  (is (= 0 (walk-sum [])))
  (is (= 4950 (walk-sum (vec (range 100)))))
  (is (= 100000 (walk-sum (vec (repeat 1000 100)))))
  (is (= [2 3 4] (walk-when [1 2 3])))
  (is (= 12 (walk-2nd 0 [1 2 3])))
  (is (= 14 (walk-let [1 2 3])))
  (is (= ["a" "b"] (walk-side ["a" "b"])))
  (is (= 6 (walk-nested [[1 2] [] [3]]))))

(deftest a-list-walks-by-index-over-one-builder
  (is (= 15 (walk-sum (list 1 2 3 4 5))))
  (is (= 0 (walk-sum (list))))
  (is (= 4950 (walk-sum (apply list (range 100)))))
  (is (= 2 (walk-cond (list 1 2))))
  (is (= 14 (walk-let (list 1 2 3))))
  (is (= [:a nil "s"] (walk-side (list :a nil "s"))))
  (is (= 6 (walk-nested [(list 1 2) () (list 3)]))))

(deftest anything-else-walks-as-written
  (is (= 15 (walk-sum '(1 2 3 4 5))))
  (is (= 15 (walk-sum (range 1 6))))
  (is (= 6 (walk-sum #{1 2 3})))
  (is (= 0 (walk-sum nil)))
  (is (= [2 3] (walk-when (list 1 2))))
  (is (= 2 (walk-cond [1 2 nil 4])))
  (is (= [3 2 1] (walk-bare [7 8 9])))
  (is (= 6 (walk-rest [1 2 3]))))

(deftest x-is-evaluated-once
  (let [c (atom 0)]
    (is (= 6 (walk-once c [1 2 3])))
    (is (= 1 @c))
    (is (= 6 (walk-once c '(1 2 3))))
    (is (= 2 @c))))
