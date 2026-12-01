;; inliner_callee_test.vs — U3 (P3, wave 8, 2026-11-30): THE PROVEN CALLEE and THE INLINED CLOSURE of THE INLINER
;; (program_runtime.vs il_call / il_splice / il_subwalk / il_lfn). A template's name passed as an arg is substituted and
;; the copy's calls of it are inlined; a let-bound fn literal's calls are inlined with its captures kept. Every answer is
;; Clojure 1.12's (JDK 21, this box, 2026-11-30). The allocation pins are the unit's bar: closure-call and hof-call over
;; 100,000 iterations allocate nothing an iteration (before: 1.686 blocks an op, p3-callee-hand.txt). No Java interop.
(ns inliner-callee-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn f1 [x] (+ x 3))
(defn add [a b] (+ a b))
(defn apply-f [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc)))
(defn twice [f x] (f (f x)))
(defn both [f g x] (+ (f x) (g x)))
(defn keep-and-call [f xs] [(f 1) (mapv f xs)])
(defn closure-call [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc))))
(defn closure2 [a b] (let [h (fn [x y] (* (+ x a) (- y b)))] [(h 1 2) (h a b) (h (+ a 1) (* b 2))]))
(defn closure-inner-let [k] (let [g (fn [x] (let [y (* x 2)] (+ y k)))] [(g 1) (g 10) (g (g 3))]))
(defn closure-escapes [k] (let [g (fn [x] (+ x k))] [(g 5) (mapv g [1 2 3])]))
(defn closure-in-loop [n] (loop [i 0 acc []] (if (< i n) (let [g (fn [x] (* x i))] (recur (inc i) (conj acc (g 10)))) acc)))
(defn named-self [n] (let [g (fn fact [x] (if (< x 2) 1 (* x (fact (dec x)))))] (g n)))
(defn hof-call [n] (apply-f f1 n))
(defn apply-add [n] (apply-f #(add % 1) n))

(defn allocs-of [f]
  (f)
  (vs.core/start-alloc-tracking)
  (f)
  (reduce + (map :allocs (vs.core/stop-alloc-tracking))))

(deftest proven-callee-answers
  (is (= 5000250000 (hof-call 100000)))
  (is (= 7 (twice f1 1)))
  (is (= 24 (both f1 inc 10)))
  (is (= [4 [4 5]] (keep-and-call f1 [1 2])))
  (is (= 55 (apply-add 10))))

(deftest inlined-closure-answers
  (is (= 5000650000 (closure-call 100000 7)))
  (is (= [-8 0 28] (closure2 3 4)))
  (is (= [7 25 27] (closure-inner-let 5)))
  (is (= [7 [3 4 5]] (closure-escapes 2)))
  (is (= [0 10 20 30] (closure-in-loop 4)))
  (is (= 120 (named-self 5))))

(deftest callee-allocations
  (testing "100,000 iterations: nothing boxed an iteration (before: 168,588 blocks)"
    (is (< (allocs-of #(closure-call 100000 7)) 100))
    (is (< (allocs-of #(hof-call 100000)) 100))))
