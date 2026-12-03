;; p10_ident_test.vs — P10's emitter arm (THE SAME-WORD TEST, jit_wasm.vs w5-ident-test? / backend.vs d-ident-test):
;; (identical? a b) and (= x :kw) in test position, each operand a local or a keyword literal, answer the same word inline
;; and leave every other case to the call. Every answer here is the call's.
(ns p10-ident-test
  (:require [clojure.test :refer [deftest is]]))

(defn ident-count [n a b] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? a b) (inc acc) acc)) acc)))
(defn kw-ident-count [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? k :a) (inc acc) acc)) acc)))
(defn kw-eq-count [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc)))
(defn kw-eq-count-left [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= :a k) (inc acc) acc)) acc)))

(deftest the-same-word-is-identical
  (let [v (vec (range 100)) m {:a 1}]
    (is (= 10 (ident-count 10 v v)))
    (is (= 10 (ident-count 10 m m)))
    (is (= 10 (ident-count 10 nil nil)))
    (is (= 10 (ident-count 10 7 7)))
    (is (= 10 (ident-count 10 :a :a)))))

(deftest a-keyword-made-at-run-time
  (let [k (keyword (str "a"))]
    (is (= 10 (kw-ident-count 10 k)))
    (is (= 10 (kw-eq-count 10 k)))
    (is (= 10 (kw-eq-count-left 10 k)))
    (is (= 0 (kw-ident-count 10 :b)))
    (is (= 0 (kw-eq-count 10 :b)))
    (is (= 0 (kw-eq-count 10 "a")))
    (is (= 0 (kw-eq-count 10 nil)))))

(deftest other-cases-keep-the-call
  (let [nan (/ 0.0 0.0) d 1.5 big 5000000000]
    (is (= 0 (ident-count 10 nan nan)))
    (is (= 10 (ident-count 10 d d)))
    (is (= 10 (ident-count 10 big big)))
    (is (= 0 (ident-count 10 [1] [1])))
    (is (= 10 (ident-count 10 "ab" (str "a" "b"))))))
