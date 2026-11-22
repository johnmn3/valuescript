;; tatwd_u3_view_test.vs — TATWD U3, wave 2 lane L1: the view behind `sequence` and `eduction` (core.vs prog-h-xv-*,
;; docs/transducers-from-the-ground-up.md §5.4; operator rulings 2026-11-22 (b) the chunk chain [items count next] and (a)
;; Clojure's eduction: its transducer re-run on every reduce, no cache). Every expectation is JVM Clojure 1.12's.
(ns tatwd-u3-view-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest sequence-is-the-view
  (testing "the outputs, every transducer shape"
    (is (= '(2 3 4) (sequence (map inc) [1 2 3])))
    (is (= '(1 2 3) (sequence cat [[1 2] [3]])))
    (is (= '(2 3) (sequence (comp (map inc) (take 2)) [1 2 3 4])))
    (is (= '([1 2] [3]) (sequence (partition-all 2) [1 2 3])))
    (is (= '(1 2 3) (take 3 (sequence (map inc) (range)))))
    (is (= () (sequence (map inc) [])))
    (is (nil? (seq (sequence (filter odd?) [2 4]))))
    (is (= 1 (first (sequence cat (repeat [1])))))
    (is (= 43 (count (sequence (mapcat (fn [x] (repeat x x))) [1 2 40])))))
  (testing "reduce reads the chunks, seeded and not, with an early exit"
    (is (= 2500 (reduce + 0 (sequence (comp (filter even?) (map inc)) (range 100)))))
    (is (= 9 (reduce + (sequence (map inc) [1 2 3]))))
    (is (= 0 (reduce + (sequence (map inc) []))))
    (is (= 6 (reduce + (sequence (map inc) [5]))))
    (is (= 820 (reduce (fn [a x] (if (> x 40) (reduced a) (+ a x))) 0 (sequence (map inc) (range 100)))))
    (is (= 5049 (reduce + 0 (rest (sequence (map inc) (range 100)))))))
  (testing "the seq face reads as before"
    (is (= 100 (count (sequence (map inc) (range 100)))))
    (is (= 71 (nth (sequence (map inc) (range 100)) 70)))
    (is (= (vec (range 1 41)) (vec (sequence (map inc) (range 40)))))
    (is (false? (chunked-seq? (sequence (map inc) [1 2]))))
    (is (true? (chunked-seq? (seq (sequence (map inc) [1 2])))))
    (is (= clojure.lang.LazySeq (class (sequence (map inc) [1]))))
    (is (= "(2 3)" (pr-str (sequence (map inc) [1 2]))))))

(deftest sequence-realizes-as-clojure-does
  (testing "one output buffered at construction, a chunk of 32 a realization, each element realized once"
    (let [n (atom 0)
          s (sequence (map (fn [x] (swap! n inc) x)) (range 1 50))]
      (is (= [1 32 49] [@n (do (first s) @n) (do (nth s 32) @n)]))))
  (testing "a reduce realizes the chunks it reads: a second reduce, or a walk, runs nothing"
    (let [calls (atom 0)
          s (sequence (map (fn [x] (swap! calls inc) (inc x))) [1 2 3])]
      (is (= 9 (reduce + 0 s)))
      (is (= 9 (reduce + 0 s)))
      (is (= 3 @calls))
      (is (realized? s))
      (is (= [2 3 4] (vec s)))
      (is (= 3 @calls)))))

(deftest eduction-is-clojures
  (testing "the answers"
    (is (= '(3 4 5 6) (eduction (map inc) (map inc) [1 2 3 4])))
    (is (= 1 (first (eduction (map inc) (range)))))
    (is (= 9 (reduce + 0 (eduction (filter odd?) [1 2 3 4 5]))))
    (is (= [2 4] (into [] (eduction (filter odd?) (map inc) [1 2 3 4])))))
  (testing "a fn transducer over an unbounded source: lazy (before: an eager transduce that never returned)"
    (is (= 1 (first (eduction cat (repeat [1])))))
    (is (= [1 1 1] (vec (take 3 (eduction cat (repeat [1])))))))
  (testing "nothing runs at construction; every reduce runs the transformation afresh"
    (let [calls (atom 0)
          e (eduction (map (fn [x] (swap! calls inc) x)) [1 2 3])]
      (is (= 0 @calls))
      (is (= 6 (reduce + 0 e)))
      (is (= 6 (reduce + 0 e)))
      (is (= 6 @calls))
      (is (= 6 (reduce + e)))
      (is (= 9 @calls)))))
