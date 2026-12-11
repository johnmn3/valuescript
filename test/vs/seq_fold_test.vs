;; seq_fold_test.vs — THE SEQ CURSOR'S FOLD (P, 2026-12-07; analyzer.vs sc-fold-site, core.vs prog-h-ld-sum): the hand walk
;;   (loop [s (seq X) a INIT] (if s (recur (next s) (+ a (first s))) a))
;; asks core for the sum first — a kernel vector's leaves or a kernel list's nodes, read where they lie when every element
;; is a small Long — and runs the cursor's loop for anything core does not serve. Every answer and every throw below is
;; the loop's as written (each expected value is Clojure's, checked on the JVM); a walk of any other shape never asks.
(ns seq-fold-test
  (:require [clojure.test :refer [deftest is]]))

(defn sum [x] (loop [s (seq x) a 0] (if s (recur (next s) (+ a (first s))) a)))
(defn sum-from [i x] (loop [s (seq x) a i] (if s (recur (next s) (+ a (first s))) a)))
(defn sum-acc-first [i x] (loop [a i s (seq x)] (if s (recur (+ a (first s)) (next s)) a)))
(defn prod [x] (loop [s (seq x) a 1] (if s (recur (next s) (* a (first s))) a)))
(defn diff [i x] (loop [s (seq x) a i] (if s (recur (next s) (- a (first s))) a)))
(defn hi [i x] (loop [s (seq x) a i] (if s (recur (next s) (max a (first s))) a)))
(defn lo [i x] (loop [s (seq x) a i] (if s (recur (next s) (min a (first s))) a)))
(defn band [i x] (loop [s (seq x) a i] (if s (recur (next s) (bit-and a (first s))) a)))
(defn bor [x] (loop [s (seq x) a 0] (if s (recur (next s) (bit-or a (first s))) a)))
(defn bxor [x] (loop [s (seq x) a 0] (if s (recur (next s) (bit-xor a (first s))) a)))
;; shapes that never ask (another reducer, another step, a third binding, an INIT that evaluates): the loop as written
(defn sum-flipped [x] (loop [s (seq x) a 0] (if s (recur (next s) (+ (first s) a)) a)))
(defn sum-twice [x] (loop [s (seq x) a 0] (if s (recur (next s) (+ a (first s) (first s))) a)))
(defn sum-count [x] (loop [s (seq x) a 0 n 0] (if s (recur (next s) (+ a (first s)) (inc n)) [a n])))
(defn sum-inc [x] (loop [s (seq x) a 0] (if s (recur (next s) (+ a (inc (first s)))) (inc a))))
(defn sum-own-plus [x] (let [+ (fn [a b] (str a b))] (loop [s (seq x) a ""] (if s (recur (next s) (+ a (first s))) a))))
(defn sum-init-call [c x] (loop [s (seq x) a (swap! c inc)] (if s (recur (next s) (+ a (first s))) a)))
(defn conj-walk [x] (loop [s (seq x) a []] (if s (recur (next s) (conj a (first s))) a)))
(defn nested [n l] (loop [k 0 acc 0] (if (< k n) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn once [c x] (loop [s (seq (do (swap! c inc) x)) a 0] (if s (recur (next s) (+ a (first s))) a)))

(deftest the-walk-is-the-reduce
  (is (= 15 (sum [1 2 3 4 5])))
  (is (= 15 (sum (list 1 2 3 4 5))))
  (is (= 15 (sum '(1 2 3 4 5))))
  (is (= 15 (sum (range 1 6))))
  (is (= 15 (sum (map inc (range 5)))))
  (is (= 6 (sum #{1 2 3})))
  (is (= 499500 (sum (vec (range 1000)))))
  (is (= 499500 (sum (apply list (range 1000)))))
  (is (= 4999950000 (sum (range 100000))))
  (is (= 7.5 (sum [1 2.5 4])))
  (is (= 3/2 (sum [1/2 1])))
  (is (= 25 (sum-from 10 [1 2 3 4 5])))
  (is (= 25 (sum-acc-first 10 (list 1 2 3 4 5))))
  (is (= 120 (prod [1 2 3 4 5])))
  (is (= 120 (prod (list 1 2 3 4 5))))
  (is (= -5 (diff 10 [1 2 3 4 5])))
  (is (= 9 (hi 0 [3 9 2])))
  (is (= 9 (hi 0 (list 3 9 2))))
  (is (= -4 (lo 0 [3 -4 2])))
  (is (= 4 (band 12 [6 5])))
  (is (= 7 (bor (list 1 2 4))))
  (is (= 6 (bxor [1 2 4 1]))))

(deftest nothing-to-walk-answers-the-init
  (is (= 0 (sum nil)))
  (is (= 0 (sum [])))
  (is (= 0 (sum ())))
  (is (= 0 (sum (list))))
  (is (= 0 (sum {})))
  (is (= 0 (sum "")))
  (is (= :k (sum-from :k nil)))
  (is (= :k (sum-from :k [])))
  (is (nil? (sum-from nil ())))
  (is (= "s" (sum-acc-first "s" nil)))
  (is (= 1 (prod nil))))

(deftest a-step-that-throws-throws
  (is (thrown? Exception (sum [1 :a 3])))
  (is (thrown? Exception (sum (list 1 "b"))))
  (is (thrown? Exception (sum "ab")))
  (is (thrown? Exception (sum {:a 1})))
  (is (thrown? Exception (sum-from :k [1])))
  (is (thrown? Exception (sum [1 nil])))
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): a long + or * past the range
  ;; wraps, the wasm instruction's answer, and throws "long overflow" only under --long-overflow throw. Before:
  ;; ArithmeticException in every program
  (let [d1 (fn [wrapped] (if (= :throw (vs.core/long-overflow-mode)) "long overflow" wrapped))
        omsg (fn [f] (try (f) (catch ArithmeticException e (ex-message e))))]
    (is (= (d1 -9223372036854775808) (omsg #(sum [9223372036854775807 1]))))
    (is (= (d1 -2) (omsg #(prod (list 9223372036854775807 2)))))))

(deftest any-other-shape-answers-as-written
  (is (= 15 (sum-flipped [1 2 3 4 5])))
  (is (= 15 (sum-flipped (list 1 2 3 4 5))))
  (is (= 12 (sum-twice [1 2 3])))
  (is (= [6 3] (sum-count (list 1 2 3))))
  (is (= 10 (sum-inc [1 2 3])))
  (is (= "abc" (sum-own-plus ["a" "b" "c"])))
  (is (= "abc" (sum-own-plus (list "a" "b" "c"))))
  (is (= [1 2 3] (conj-walk (list 1 2 3))))
  (let [c (atom 10)]
    (is (= 17 (sum-init-call c [1 2 3])))
    (is (= 11 @c))))

(deftest the-walk-inside-a-loop-and-x-once
  (is (= 30 (nested 5 (list 1 2 3))))
  (is (= 30 (nested 5 [1 2 3])))
  (is (= 0 (nested 0 [1 2 3])))
  (is (= 0 (nested 3 nil)))
  (let [c (atom 0)]
    (is (= 6 (once c [1 2 3])))
    (is (= 1 @c))
    (is (= 6 (once c (list 1 2 3))))
    (is (= 2 @c))
    (is (= 0 (once c nil)))
    (is (= 3 @c))))
