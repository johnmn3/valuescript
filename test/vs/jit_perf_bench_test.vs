(ns jit-perf-bench-test
  "P1-P6 - Numeric ops route to boxed tower calls; no unboxed integer rung in hot loops (PERFORMANCE x6).

   Gap doc section 6: the numeric-boxing family. w5-arith-rt (vs/src/vs/jit_wasm.vs:4266)
   types i32 only when every operand is a fold-safe int literal; any non-literal
   operand (a loop var, a param) -> 0x7c (f64), the boxed numeric-tower route.
   Consequence: (+ i 1), (* acc 2), (inc i) with a loop-carried i all take the
   boxed f64 tower call PER ITERATION.

   Baseline/prototype: the loop2 work demonstrated 1M iterations 122.75 ms ->
   11.27 ms (10.9x) via kernel eval with an unboxed integer rung. The JIT
   wasm-emission arm has no such rung.

   Each benchmark below runs its loop 3x in-process (System/nanoTime, WASI
   clock_time_get, monotonic -- the mmap_bench.vs precedent), prints each run
   and the MEDIAN ms/1M iters, and asserts the computed value is correct (so
   the loop cannot be dead-code eliminated and the timing measures real work).
   These are benchmarks, not bug tests: they PASS today and record the BEFORE
   number. Re-run after the unboxed-integer-rung fix for the AFTER number.
   Target (per plan): within 2x of the loop2 unboxed reference (11.27 ms/1M);
   P6 is the no-regression guard for the float path.

   j.slaa.us is a shared box: medians are RATIOS vs the loop2 reference, never
   absolutes. Recorded before-numbers live in jit_bench_baselines.edn."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- now-ms [] (/ (System/nanoTime) 1000000.0))

(defn- median3 [a b c]
  (let [x (sort [a b c])] (nth x 1)))

(defn- bench3
  "Run (f) 3x, print each run and the median ms, return [result median]."
  [label f]
  (let [[r1 t1] (let [t0 (now-ms) r (f)] [r (- (now-ms) t0)])
        [r2 t2] (let [t0 (now-ms) r (f)] [r (- (now-ms) t0)])
        [r3 t3] (let [t0 (now-ms) r (f)] [r (- (now-ms) t0)])
        med (median3 t1 t2 t3)]
    (println (str "  " label ": run1=" t1 "ms run2=" t2 "ms run3=" t3
                  "ms median=" med "ms/1M iters"))
    [r1 med]))

(deftest bench-loop-int-add
  (testing "P1: the loop2 shape -- (+ acc i) / (inc i) with var operands"
    (let [[r med] (bench3 "P1 bench-loop-int-add"
                          (fn [] (loop [i 0 acc 0]
                                   (if (< i 1000000) (recur (inc i) (+ acc i)) acc))))]
      (is (= 499999500000 r) "P1 value wrong: the loop is not measuring what it should")
      (println (str "  P1 ratio vs loop2-unboxed-ref (11.27ms): " (/ med 11.27) "x")))))

(deftest bench-loop-int-mul
  (testing "P2: * on var operands (w5-mul-rt-n path)"
    ;; NOTE: the plan's as-written program (recur (inc i) (* acc 3)) throws
    ;; ArithmeticException integer overflow (3^1000000) -- the plan's "constant
    ;; factor keeps the value in i32 range" is wrong, the growth is exponential.
    ;; This preserves the intent: (* i 3) on a loop-carried var each iteration.
    (let [[r med] (bench3 "P2 bench-loop-int-mul"
                          (fn [] (loop [i 0 acc 0]
                                   (if (< i 1000000) (recur (inc i) (+ acc (* i 3))) acc))))]
      (is (= 1499998500000 r) "P2 value wrong")
      (println (str "  P2 ratio vs loop2-unboxed-ref (11.27ms): " (/ med 11.27) "x")))))

(deftest bench-nary-arith
  (testing "P3: n-ary + over four loop-carried vars (w5-arith-rt-n path)"
    ;; NOTE: the plan's as-written program feeds the n-ary sum back into the
    ;; vars and overflows. This keeps a,b,c,d loop-carried and bounded while
    ;; (+ a b c d) -- the n-ary var-operand shape -- runs every iteration.
    (let [[r med] (bench3 "P3 bench-nary-arith"
                          (fn [] (loop [i 0 a 1 b 2 c 3 d 4 acc 0]
                                   (if (< i 1000000)
                                     (recur (inc i) a b c d (+ acc (+ a b c d)))
                                     acc))))]
      (is (= 10000000 r) "P3 value wrong")
      (println (str "  P3 ratio vs loop2-unboxed-ref (11.27ms): " (/ med 11.27) "x")))))

(deftest bench-compare-branch
  (testing "P4: < comparison in the loop-test position (+ inc step)"
    (let [[r med] (bench3 "P4 bench-compare-branch"
                          (fn [] (loop [i 0] (if (< i 1000000) (recur (inc i)) i))))]
      (is (= 1000000 r) "P4 value wrong")
      (println (str "  P4 ratio vs loop2-unboxed-ref (11.27ms): " (/ med 11.27) "x")))))

(deftest bench-inc-dec
  (testing "P5: unary inc/dec on var operands (w5-unary-rt path)"
    (let [[r med] (bench3 "P5 bench-inc-dec"
                          (fn [] (loop [i 1000000 acc 0]
                                   (if (< 0 i) (recur (dec i) (inc acc)) acc))))]
      (is (= 1000000 r) "P5 value wrong")
      (println (str "  P5 ratio vs loop2-unboxed-ref (11.27ms): " (/ med 11.27) "x")))))

(deftest bench-f64-accum
  (testing "P6: float-path guard -- the f64 box/unbox churn cost (no-regression guard)"
    (let [[r med] (bench3 "P6 bench-f64-accum"
                          (fn [] (loop [i 0 acc 0.0]
                                   (if (< i 1000000) (recur (inc i) (+ acc 0.5)) acc))))]
      (is (= 500000.0 r) "P6 value wrong")
      (println (str "  P6 median (float-path baseline, guard against integer-rung regression): "
                    med "ms/1M iters")))))
