;; rung_range_test.vs — c-speed Unit 1, F3r: THE RANGE PROOF (jit_wasm.vs w5-rng / w5-range-safe?, vs.wasm.backend's d-emit-rung
;; arms; PLAN.md §2.C F3r, §3 Unit 1 tests). A checked long + - * inc dec emits the bare i64 op only when an interval over its
;; operands' own subtrees rules overflow out; otherwise E1's exact overflow flag stays. So:
;;   - every UNPROVEN overflow edge still throws the numeric tower's ArithmeticException (a loop cursor and an accumulator — the
;;     loop-carried rule is not built, so their checks stay; an unsigned shift by 1 or 2; a bit-and with Long/MAX_VALUE, a literal
;;     past the 2^61 cap; a product of two 2^32-wide operands; a `rem` added to a near-max literal; `count`);
;;   - every PROVEN op answers the exact value at its interval's edge (two byte masks, two i32 casts multiplied, two shifts by 3,
;;     two shifts by 33 multiplied);
;;   - `count` is never a bound: a count added to a near-max long throws at exactly MAX + 1. (The plan's `(count (range 1e10))`
;;     is not evaluated here: whether this runtime counts a range without realizing it is not what this file tests.)
;; Each row is one loop frame (the rung). The literals are written out, not Long/MAX_VALUE: on the pair this was written
;; against a program namespace's Long/MAX_VALUE did not compile (MEASURED 2026-11-06: `X 2 0 1585 macroexpand: the macro
;; java.lang.Double/def-nan is not loaded`). Expected values: Clojure's. MEASURED (2026-11-06, the pair before Unit 1): the
;; cursor row throws ArithmeticException.
(ns rung-range-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── unproven: the loop-carried cursor and accumulator ────────────────────────────────────────────────────────────────────
(defn cursor-from [s] (loop [i (- 9223372036854775807 s)] (if (< i 0) i (recur (inc i)))))
(defn acc-steps [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc 1000000000000000000)) acc)))
(defn acc-down [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (- acc 1000000000000000000)) acc)))
(defn dec-from [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (dec x)) r)))
(defn neg-of [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (- 0 x)) r)))

(deftest loop-carried-values-keep-their-check
  (is (thrown? ArithmeticException (cursor-from 2)) "inc past Long/MAX_VALUE")
  (is (= 9000000000000000000 (acc-steps 9)))
  (is (thrown? ArithmeticException (acc-steps 10)))
  (is (= -9000000000000000000 (acc-down 9)))
  (is (thrown? ArithmeticException (acc-down 10)))
  (is (thrown? ArithmeticException (dec-from -9223372036854775808 1)))
  (is (= -9223372036854775808 (dec-from -9223372036854775807 1)))
  (is (thrown? ArithmeticException (neg-of -9223372036854775808 1)))
  (is (= 9223372036854775807 (neg-of -9223372036854775807 1))))

;; ── unproven: shapes the interval cannot bound ───────────────────────────────────────────────────────────────────────────
(defn ushr1-sum [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (unsigned-bit-shift-right x 1) (unsigned-bit-shift-right x 1))) r)))
(defn ushr1-times2 [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (* (unsigned-bit-shift-right x 1) 2)) r)))
(defn mask-max-inc [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (inc (bit-and x 9223372036854775807))) r)))
(defn ushr32-sq [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (* (unsigned-bit-shift-right x 32) (unsigned-bit-shift-right x 32))) r)))
(defn rem-near-max [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (rem x 10) 9223372036854775800)) r)))
(defn count-plus [s k n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (count s) k)) r)))

(deftest unproven-edges-throw
  (testing "an unsigned shift by 1: [0, 2^63-1] is past the cap"
    (is (= 6 (ushr1-sum 6 1)))
    (is (thrown? ArithmeticException (ushr1-sum -1 1)))
    (is (= 6 (ushr1-times2 6 1)))
    (is (thrown? ArithmeticException (ushr1-times2 -1 1))))
  (testing "bit-and with a literal past the cap"
    (is (= 6 (mask-max-inc 5 1)))
    (is (thrown? ArithmeticException (mask-max-inc -1 1))))
  (testing "a product of two 2^32-wide operands"
    (is (= 0 (ushr32-sq 4294967295 1)))
    (is (thrown? ArithmeticException (ushr32-sq -1 1))))
  (testing "a rem added to a near-max literal"
    (is (= 9223372036854775807 (rem-near-max 7 1)))
    (is (= 9223372036854775799 (rem-near-max -1 1)))
    (is (thrown? ArithmeticException (rem-near-max 9 1))))
  (testing "count is never a bound: a string's and a vector's"
    (is (= 9223372036854775807 (count-plus "abc" 9223372036854775804 1)))
    (is (thrown? ArithmeticException (count-plus "abc" 9223372036854775805 1)))
    (is (= 9223372036854775807 (count-plus [1 2 3] 9223372036854775804 1)))
    (is (thrown? ArithmeticException (count-plus [1 2 3] 9223372036854775805 1)))
    (is (thrown? ArithmeticException (count-plus "héllo" 9223372036854775803 1)) "5 chars")))

;; ── proven: the bare op answers the exact value at the interval's edge ───────────────────────────────────────────────────
(defn band-sum [x n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (+ (bit-and x 255) (bit-and (- x i) 255)))) acc)))
(defn i32-prod [a b n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (* (unchecked-int a) (unchecked-int b))) r)))
(defn ushr3-sum [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (unsigned-bit-shift-right x 3) (unsigned-bit-shift-right x 3))) r)))
(defn ushr33-sq [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (* (unsigned-bit-shift-right x 33) (unsigned-bit-shift-right x 33))) r)))
(defn rem-sum [x y n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (- (rem x 1000) (rem y 1000))) r)))
(defn minmax-sum [x y n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (min (bit-and x 255) (bit-and y 255)) (max (bit-and x 255) 7))) r)))

(deftest proven-ops-are-exact
  (is (= 1527 (band-sum -1 3)) "510 + 509 + 508")
  (is (= 4611686018427387904 (i32-prod -2147483648 -2147483648 1)) "2^62")
  (is (= -4611686016279904256 (i32-prod 2147483647 -2147483648 1)))
  (is (= 1 (i32-prod 4294967297 1 1)) "unchecked-int wraps its operand first")
  (is (= 4611686018427387902 (ushr3-sum -1 1)) "2 x (2^61 - 1)")
  (is (= 4611686014132420609 (ushr33-sq -1 1)) "(2^31 - 1)^2")
  (is (= 1998 (rem-sum 999 -999 1)))
  (is (= -1998 (rem-sum -999 999 1)))
  (is (= 510 (minmax-sum -1 -1 1)) "min 255 + max 255")
  (is (= 7 (minmax-sum 0 0 1))))

;; ── the bounds are longs; the compiler's bit ops are 32-bit words (jit_wasm.vs w5-rng-pow2 / w5-rng-shr-widen) ─────────────
;; (ushr x 3) of an unknown x is [0 2^61-1]; a further shift right stays within [0 2^61-1] (the sound widening), so the product
;; keeps its check and throws for x = -1: (2^32-1)^2 past Long/MAX_VALUE. On the 2026-11-06 relink the 32-bit shift of the
;; bound read [-1 -1], "within" 2^31, and the bare i64.mul wrapped (as ushr32-sq did above).
(defn shr-prod [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (* (bit-shift-right (unsigned-bit-shift-right x 3) 29) (bit-shift-right (unsigned-bit-shift-right x 3) 29))) r)))
(deftest shifted-bounds-stay-sound
  (is (= 0 (shr-prod 8 1)))
  (is (= 1 (shr-prod 4294967296 1)) "2^32 >>> 3 >> 29 = 1")
  (is (thrown? ArithmeticException (shr-prod -1 1))))

;; ── F3r' (W4): loop-carried intervals — the proof closes, the values stay exact ─────────────────────────────
;; lc-acc700: R5's trip-bounded accumulator (counter i, 100 trips, step 7) proves acc in [0 700]: bare ops,
;; exact answer. lc-acc-over: the same shape past the cap — the step interval x trips leaves the 2^61 cap, so
;; the proof refuses and the checked path throws at the same place it always did. lc-idx-seq: the scan-rows
;; idx shape (bit-and (inc idx) 4095) from -1. lc-window-cursor: a let-bound end. lc-digits5 / lc-digits19:
;; R6's geometric bound at 5 digits (T <= 18) and its refusal at 19 (checked path, still exact).
(defn lc-acc700 [] (loop [i 0 acc 0] (if (< i 100) (recur (inc i) (+ acc 7)) acc)))
(defn lc-acc-over [] (loop [i 0 acc 0] (if (< i 100) (recur (inc i) (+ acc 100000000000000000)) acc)))
(defn lc-idx-seq [] (loop [idx -1 out []] (if (>= (count out) 10) out (recur (bit-and (inc idx) 4095) (conj out idx)))))
(defn lc-window-cursor [] (let [end 1000] (loop [p 0] (if (>= p end) p (recur (+ p 8))))))
(defn lc-digits5 [] (loop [i 0 acc 0] (if (< i 5) (recur (inc i) (+ (* acc 10) 7)) acc)))
(defn lc-digits19 [] (loop [i 0 acc 0] (if (< i 19) (recur (inc i) (+ (* acc 10) 7)) acc)))

(deftest loop-carried-proven
  (is (= 700 (lc-acc700)) "trip-bounded accumulator, exact")
  (is (thrown? ArithmeticException (lc-acc-over)) "over-cap sibling keeps the checked path and throws")
  (is (= [-1 0 1 2 3 4 5 6 7 8] (lc-idx-seq)) "the idx shape from -1, exact sequence")
  (is (= 1000 (lc-window-cursor)) "window cursor to a let-bound end")
  (is (= 77777 (lc-digits5)) "digit fold, literal-bounded length 5")
  (is (= 7777777777777777777 (lc-digits19)) "19-digit sibling: checked path, exact"))
