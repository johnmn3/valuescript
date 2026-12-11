;; vs-test-timeout: 600
;; gaps: TS-U2.8
(ns u2-loop-bound-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §5.1 'Found while measuring', §3.1): a typed loop
   whose bound is an untyped local that is not a parameter stays a rung loop. The bound is read once at the loop's entry,
   unboxed behind a guard, and on anything else the loop takes its boxed copy.
   Red today (main 118cc688a50): VS_RUNG=why reads 'SCOPE-OPEN fn/1 loop first-impure=call:vs.core/num-lt' for
   (let [n (first p)] (loop … (< i n) …)): the compare over the unclassed local is the generic num-lt row, so the loop
   opens a scope an iteration and boxes i and acc past 65,535. Measured: 95,905 32-B blocks and 158 ns an iteration at
   n = 100,000, against 4 blocks and 0.53 ns with (long …) around the bound. THE PARAMETER EDGE (w5-guard-params) tests
   parameters only, so the same loop with n a parameter is free. THE INLINER puts a defn's body into its caller with the
   parameter bound to the argument, so (f (parse-long s)) inside a let takes the boxed path too."
  (:require [clojure.test :refer [deftest is]]
            [vs.memstat :as m]))

(def n 100000)

(defn- blocks [lap] (reduce + (subvec lap 0 15)))

(defn- grown
  "blocks allocated by (f (* 2 n)) less those by (f n), after one warm run (u2_loop_carry_test.vs's instrument)"
  [f]
  (f n)
  (m/lap!)
  (f n)
  (let [l1 (m/lap!)]
    (f (* 2 n))
    (let [l2 (m/lap!)]
      (- (blocks l2) (blocks l1)))))

(defn bound-from-a-read [v] (let [k (first v)] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (+ i 2))) acc))))
(defn bound-from-parse [s] (let [k (parse-long s)] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (+ i 2))) acc))))
(defn f [k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (+ i 2))) acc)))
(defn inlined-with-parse [s] (f (parse-long s)))

(deftest an-untyped-local-bound-keeps-the-loop-raw
  (is (= 5000150000 (bound-from-a-read [n])))
  (is (<= (grown (fn [k] (bound-from-a-read [k]))) 4)))

(deftest a-parsed-bound-keeps-the-loop-raw
  (is (= 5000150000 (bound-from-parse (str n))))
  (is (<= (grown (fn [k] (bound-from-parse (str k)))) 4)))

(deftest an-inlined-callee-keeps-its-loop-raw
  (is (= 5000150000 (inlined-with-parse (str n))))
  (is (<= (grown (fn [k] (inlined-with-parse (str k)))) 4)))

(deftest a-non-long-bound-still-answers
  (is (= 5 (count (loop [i 0 acc []] (if (< i (first [4.5])) (recur (inc i) (conj acc i)) acc)))))
  (is (= 0 (let [k (first [-1])] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc i)) acc))))))
