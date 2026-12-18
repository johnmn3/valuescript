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

(defn kw-eq-long [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :alphabet) (inc acc) acc)) acc)))
(defn kw-eq-ns [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :user/name) (inc acc) acc)) acc)))
(defn kw-alt [n ka kb] (loop [i 0 k ka acc 0] (if (< i n) (if (= k :a) (recur (inc i) kb (inc acc)) (recur (inc i) ka acc)) acc)))

;; A KEYWORD LITERAL'S MISS (jit_wasm.vs w5-emit-ident-kw-miss / backend.vs d-ident-kw-miss, 2026-12-18): a different
;; word than the keyword literal answers false inline when the two blocks show it (no keyword, another byte count, other
;; first bytes); the same count and first bytes, and a keyword that is not the interned block, keep the call
(deftest a-different-word-than-the-keyword-literal
  (is (= 0 (kw-eq-count 10 (keyword (str "b")))) "the same count, other text")
  (is (= 0 (kw-eq-count 10 :ab)) "another count")
  (is (= 0 (kw-eq-count 10 :abcdefgh)))
  (is (= 0 (kw-eq-count-left 10 (keyword (str "b")))))
  (is (= 0 (kw-eq-count 10 'a)))
  (is (= 0 (kw-eq-count 10 ":a")))
  (is (= 0 (kw-eq-count 10 \a)))
  (is (= 0 (kw-eq-count 10 1)))
  (is (= 0 (kw-eq-count 10 1.5)))
  (is (= 0 (kw-eq-count 10 5000000000)))
  (is (= 0 (kw-eq-count 10 true)))
  (is (= 0 (kw-eq-count 10 false)))
  (is (= 0 (kw-eq-count 10 [:a])))
  (is (= 0 (kw-eq-count 10 {:a :a})))
  (is (= 0 (kw-eq-count 10 #{:a})))
  (is (= 10 (kw-eq-count 10 (first (list :a :b)))) "a keyword read out of a list")
  (is (= 10 (kw-eq-count 10 (first '(:a :b)))))
  (is (= 10 (kw-eq-count 10 (nth [:b :a] 1))))
  (is (= 10 (kw-eq-count 10 (first (keys {:a 1})))))
  (is (= 0 (kw-eq-count 10 (second (list :a :b)))))
  (is (= 10 (kw-eq-long 10 (keyword (str "alpha" "bet")))))
  (is (= 0 (kw-eq-long 10 (keyword (str "alpha" "beT")))) "the same count and first bytes: the call's answer")
  (is (= 0 (kw-eq-long 10 :alphXbet)))
  (is (= 0 (kw-eq-long 10 :Xlphabet)))
  (is (= 0 (kw-eq-long 10 :alphabets)))
  (is (= 0 (kw-eq-long 10 :alp)))
  (is (= 10 (kw-eq-ns 10 (keyword (str "user" "/" "name")))))
  (is (= 0 (kw-eq-ns 10 :user/nam0)))
  (is (= 0 (kw-eq-ns 10 :name)))
  (is (= 5 (kw-alt 10 (keyword (str "a")) (keyword (str "b")))))
  (is (= 0 (kw-alt 10 (keyword (str "b")) (keyword (str "c")))))
  (is (= 10 (kw-alt 10 (keyword (str "a")) (keyword (str "a"))))))

(deftest other-cases-keep-the-call
  (let [nan (/ 0.0 0.0) d 1.5 big 5000000000]
    (is (= 0 (ident-count 10 nan nan)))
    (is (= 10 (ident-count 10 d d)))
    (is (= 10 (ident-count 10 big big)))
    (is (= 0 (ident-count 10 [1] [1])))
    (is (= 10 (ident-count 10 "ab" (str "a" "b"))))))
