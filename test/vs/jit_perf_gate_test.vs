;; vs-test-tier: native
;; vs-test-timeout: 300
(ns jit-perf-gate-test
  "L12 C4 (JIT-06): user-namespace arithmetic on proven operands runs within 3x of the unboxed reference.

   Plan the L12 plan C4: each of P1-P6 (the loops of vs/test/vs/jit_perf_bench_test.vs,
   whose own deftests assert only the computed value) runs within 3x the 11.27 ms-per-1M-iterations unboxed reference
   (vs/test/vs/jit_bench_baselines.edn :loop2-reference), the median of three runs, on a box whose load is under 1.5.
   The value assertion of every P-bench stays: the loop must compute what Clojure computes (a long accumulator, an
   ArithmeticException past 2^63 - this file's shapes stay inside the long range).

   VSv1 gate: test/jit_perf_gate.vs@1b37d45e (a 10M-iteration loop under 500 ms; fib(30) under 200 ms).

   RED by design until C4 lands: MEASURED on the landed builder (integration db92fabd3 + L12, 2026-10-14, box load 4-9) the
   ratios are P1 19.9x, P2 29.9x, P3 27.2x, P4 11.6x, P5 24.4x, P6 23.7x - a loop variable is a boxed Long that every
   `inc`, `<` and `+` reads and allocates through the checked tower (vs.core/num-add ... , analyzer.vs num-core-name).
   The file moves to vs/test/vs/ when green on a builder from the tree."
  (:require [clojure.test :refer [deftest is testing]]))

(def ref-ms 11.27)          ;; loop2 unboxed reference, ms per 1M iterations (jit_bench_baselines.edn)
(def bound 3.0)             ;; the plan's bound: within 3x of the reference

(defn- now-ms [] (/ (System/nanoTime) 1000000.0))

(defn- median3 [a b c] (nth (sort [a b c]) 1))

(defn- bench3
  "Run (f) three times; return [first result, median ms]."
  [f]
  (let [[r1 t1] (let [t0 (now-ms) r (f)] [r (- (now-ms) t0)])
        [r2 t2] (let [t0 (now-ms) r (f)] [r (- (now-ms) t0)])
        [r3 t3] (let [t0 (now-ms) r (f)] [r (- (now-ms) t0)])]
    [r1 (median3 t1 t2 t3)]))

(deftest p1-within-3x
  (testing "P1: (+ acc i) / (inc i) on loop-carried vars"
    (let [[r med] (bench3 (fn [] (loop [i 0 acc 0]
                                   (if (< i 1000000) (recur (inc i) (+ acc i)) acc))))]
      (is (= 499999500000 r) "P1 value")
      (is (<= med (* bound ref-ms)) (str "P1 median " med " ms/1M is over " bound "x " ref-ms)))))

(deftest p2-within-3x
  (testing "P2: * on var operands"
    (let [[r med] (bench3 (fn [] (loop [i 0 acc 0]
                                   (if (< i 1000000) (recur (inc i) (+ acc (* i 3))) acc))))]
      (is (= 1499998500000 r) "P2 value")
      (is (<= med (* bound ref-ms)) (str "P2 median " med " ms/1M is over " bound "x " ref-ms)))))

(deftest p3-within-3x
  (testing "P3: n-ary + over four loop-carried vars"
    (let [[r med] (bench3 (fn [] (loop [i 0 a 1 b 2 c 3 d 4 acc 0]
                                   (if (< i 1000000)
                                     (recur (inc i) a b c d (+ acc (+ a b c d)))
                                     acc))))]
      (is (= 10000000 r) "P3 value")
      (is (<= med (* bound ref-ms)) (str "P3 median " med " ms/1M is over " bound "x " ref-ms)))))

(deftest p4-within-3x
  (testing "P4: < in the loop-test position, inc step"
    (let [[r med] (bench3 (fn [] (loop [i 0] (if (< i 1000000) (recur (inc i)) i))))]
      (is (= 1000000 r) "P4 value")
      (is (<= med (* bound ref-ms)) (str "P4 median " med " ms/1M is over " bound "x " ref-ms)))))

(deftest p5-within-3x
  (testing "P5: unary inc/dec on var operands"
    (let [[r med] (bench3 (fn [] (loop [i 1000000 acc 0]
                                   (if (< 0 i) (recur (dec i) (inc acc)) acc))))]
      (is (= 1000000 r) "P5 value")
      (is (<= med (* bound ref-ms)) (str "P5 median " med " ms/1M is over " bound "x " ref-ms)))))

(deftest p6-within-3x
  (testing "P6: the float path (a double accumulator)"
    (let [[r med] (bench3 (fn [] (loop [i 0 acc 0.0]
                                   (if (< i 1000000) (recur (inc i) (+ acc 0.5)) acc))))]
      (is (= 500000.0 r) "P6 value")
      (is (<= med (* bound ref-ms)) (str "P6 median " med " ms/1M is over " bound "x " ref-ms)))))

;; Clojure's long semantics these loops must keep once the arithmetic is inline (the plan's stop condition: an inline
;; arm that changes a Clojure-visible result is not a fix). Guards, green today on the checked tower.
;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): the product
;; wraps (2^64 is 0), the wasm instruction's answer; under --long-overflow throw it throws "long overflow", as Clojure's
;; long arithmetic does. Before: ArithmeticException in every program
(deftest long-overflow-answers-by-mode
  (testing "(* acc 2) past 2^63 wraps, or throws ArithmeticException under --long-overflow throw"
    (is (= (if (= :throw (vs.core/long-overflow-mode)) "long overflow" 0)
           (try (loop [i 0 acc 1] (if (< i 64) (recur (inc i) (* acc 2)) acc))
                (catch ArithmeticException e (ex-message e)))))))

(deftest long-exact-past-2-53
  (testing "a long sum stays exact above 2^53 (a double accumulator would round)"
    (is (= 9007199254740993 (+ 9007199254740992 (identity 1))))))

(deftest long-class-is-long
  (testing "an integer sum is a Long, not a Double"
    (is (= java.lang.Long (class (+ (identity 1) 2))))))
