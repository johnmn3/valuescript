;; gaps: JIT-06 · constraints: L12/C4-1b (the long rung's unproven-parameter edge)
(ns jit-long-rung-param-test
  "L12 C4-1b (JIT-06), the unboxed long rung's PARAMETER edge. The rung (C4, jit_long_rung_test.vs) keeps a PROVABLY long local unboxed;
   a function PARAMETER is never provable (its argument arrives boxed, from any caller), so a loop bounded by one (`count-to`), a sum
   over one (`scale`, `add3`), a recursion on one (`fib`) kept the checked tower's boxed calls: a fresh box per `inc` / `+` / `*`.
   The change is an inline tag check at the function's entry: a parameter the body uses as an operand of a rung op is tested ONCE,
   against the tower's own Long-in-i32 predicate (a raw scalar 1..65535, or an INT32 box); when every such parameter is one the
   body runs on the unboxed rung, otherwise on the boxed body (the rung is not entered for that call), so a Double, a BigInt, a Ratio,
   a Long past i32, nil or a non-number answers exactly what the boxed body answers.

   Two halves, as jit_long_rung_test.vs: (1) ALLOCATION (load-independent): a loop bounded by a long parameter allocates under 1,000
   slab blocks over 200,000 iterations (a fresh box per `inc` through the tower otherwise: hundreds of thousands); (2) VALUES, the
   guard the change is held to: every row below is JVM Clojure 1.12.0's answer (JDK 21, measured 2026-10-15 by
   test/xfail/jit-backend/probe-long-rung-param.sh --jvm over the same shapes, the same file), a long, a Double, a BigInt, a Ratio,
   a Long past i32, a non-number, nil. But for a long overflow: it wraps, or under --long-overflow throw throws the JVM's
   \"long overflow\" (type-system unit N, 2026-12-11), as in jit_long_rung_test.vs.

   THE INLINER (program_runtime.vs, sim-fixes-2 D1) copies a small defn of the caller's namespace into the caller (its params let-bound to
   the call's arguments), so a direct call of `scale` from a row runs the row's copy, not `scale`'s own frame. A shape whose own frame must
   run is one the inliner refuses (a loop, a recursion: `count-to`, `sum-to`, `dbl-acc`, `fib`) or one called as a VALUE (`map`): the
   `via-` rows. Each row is a zero-argument frame that binds nothing host-typed (an inlined host argument would be a let-bound, hence
   held, value), so it also runs as a plain program (the probe) on a builder whose runtime lacks the binding-site hold legs."
  (:require [clojure.test :refer [deftest is testing]]))

;; ── the shapes: a parameter an operand of a rung op ────────────────────────────────────────────────────────────────────────
(defn- count-to [n] (loop [i 0] (if (< i n) (recur (inc i)) i)))
(defn- sum-to [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn- dbl-acc [n] (loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ acc 0.5)) acc)))
(defn- fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))
(declare od?)
(defn- ev? [n] (if (zero? n) true (od? (dec n))))
(defn- od? [n] (if (zero? n) false (ev? (dec n))))
(defn- step-down [i] (if (< 0 i) (recur (dec i)) i))
;; a param that is an operand of arithmetic in VALUE position only (the frame's result) gains nothing from being unboxed: no guard
(defn- scale [x] (* x 3))
(defn- add3 [a b] (+ a b 3))
;; the same arithmetic as a let binding's init: a rung local, so the param is tested at entry and the arithmetic runs unboxed
(defn- scale-let [x] (let [y (* x 3)] (+ y 1)))
(defn- add-let [a b] (let [s (+ a b 3)] (* s 2)))
;; a loop variable initialised from the parameter (the whole init of a loop binding): a long under the edge, its accumulator a long
(defn- down-from [n] (loop [i n acc 0] (if (> i 0) (recur (dec i) (+ acc i)) acc)))
;; the parameter itself captured by a closure (the original box: a guarded parameter's boxed read is free) beside a rung local (k) that a generic
;; `+` reads BOXED from the rung body's copy of the local range. (A closure over the LET LOCAL itself is a different shape: the analyzer wraps a captured
;; let local's init in identity, vs.core/prog--identity, so the local is a host binding and its parameter is not a rung operand: that frame is not guarded.)
;; call-thunk loops, so THE INLINER leaves its frame and the closure is formed
(defn- call-thunk [f] (loop [i 0] (if (< i 1) (recur (inc i)) (f))))
(defn- cap-n [n] (let [k (* n 2)] (+ k (call-thunk (fn [] n)))))
;; a fused test on the param, the param then read BOXED (the frame's result; a generic consumer): its own local, no box
(defn- echo-big [n] (if (< n 0) :neg n))
(defn- tag [n] (if (< n 3) (str "s" n) :big))

;; ── rows: direct calls of the shapes whose own frame runs (a loop, a recursion) ────────────────────────────────────────────
(defn- row-long [] [(count-to 10) (count-to 0) (count-to -3) (count-to 70000) (sum-to 1000) (fib 15) (count-to 65536) (sum-to 65537)])
(defn- row-mutual [] [(ev? 10) (ev? 7) (ev? 0) (od? 9) (ev? 3001)])
(defn- row-recur [] [(step-down 100000) (step-down 0) (step-down -3)])
(defn- row-double [] [(count-to 5.0) (count-to 2.5) (dbl-acc 10) (dbl-acc 10.0) (fib 15.0) (ev? 5.0)])
;; step-down is small and non-looping (a fn-level recur): THE INLINER copies it into its caller, a let of the Double argument there, so it has a row of its own
(defn- row-double-step [] [(step-down 4.5)])
(defn- row-bigint [] [(count-to 5N) (fib 10N)])
(defn- row-ratio [] [(count-to 5/2)])
(defn- row-down-long [] [(down-from 5) (down-from 0) (down-from -3) (down-from 100000)])
(defn- row-down-other [] [(down-from 4.5) (down-from 5N) (down-from 5/2)])

;; ── rows: the small shapes called as VALUES (their own frames run) ─────────────────────────────────────────────────────────
(defn- via-long [] (vec (map scale [7 0 65535 65536 2147483647 -2147483648 3000000000 -1])))
(defn- via-let-long [] (vec (map scale-let [7 0 65535 65536 2147483647 -2147483648 3000000000 -1])))
;; the same let shapes over i32-range arguments only: every call runs the RUNG body (a past-i32 argument runs the boxed body, whose let is a held host binding)
(defn- via-let-i32 [] (vec (map scale-let [7 0 65535 65536 2147483647 -2147483648 -1])))
(defn- via-add-let-i32 [] (vec (map add-let [1 0 65535 2147483647 -3] [2 0 1 2147483647 -2147483648])))
(defn- via-add-long [] (vec (map add3 [1 0 65535 2147483647 1 -3] [2 0 1 2147483647 3000000000 -2147483648])))
(defn- via-add-let-long [] (vec (map add-let [1 0 65535 2147483647 1 -3] [2 0 1 2147483647 3000000000 -2147483648])))
(defn- via-boxed-read [] (vec (map echo-big [5 -5 3000000000 0 65535 -1])))
(defn- via-tag [] (vec (map tag [1 5 -2 0 3 2])))
(defn- via-double [] (vec (map scale [1.5 -0.5 2.0])))
(defn- via-let-double [] (vec (map scale-let [1.5 -0.5 2.0])))
(defn- via-mixed [] (vec (map add-let [1 2.5 2.5 1] [2.5 1 3 4.5])))
(defn- via-echo-double [] (vec (map echo-big [2.5 -2.5 7N 1/2])))
(defn- via-bigint [] (vec (map scale [3N 100000000000000000000N])))
(defn- via-let-bigint [] (vec (map scale-let [3N 1/2])))
(defn- via-add-bigint [] (vec (map add-let [1 2N] [2N 1])))
(defn- via-tag-non-long [] (vec (map tag [1.5 2N 1/2])))
(defn- via-capture [] (vec (map cap-n [3 0 -4 70000 2147483647])))
(defn- via-capture-other [] (vec (map cap-n [2.5 5N])))

;; ── rows: an exception answers the boxed body's class ──────────────────────────────────────────────────────────────────────
(defn- thr-str [] (count-to "x"))
(defn- thr-nil [] (count-to nil))
(defn- thr-down-nil [] (down-from nil))
(defn- thr-down-str [] (down-from "x"))
(defn- thr-kw [] (vec (map scale [:k])))
(defn- thr-nil-arg [] (vec (map add3 [1] [nil])))
(defn- thr-let-kw [] (vec (map scale-let [:k])))
(defn- thr-let-nil [] (vec (map add-let [1] [nil])))
(defn- thr-let-str [] (vec (map add-let ["x"] [1])))
(defn- thr-tag-nil [] (vec (map tag [nil])))
(defn- ov-scale [] (vec (map scale [4611686018427387904])))
(defn- ov-add3 [] (vec (map add3 [9223372036854775807] [1])))
(defn- ov-add3-b [] (vec (map add3 [1] [9223372036854775807])))
(defn- ov-let-scale [] (vec (map scale-let [4611686018427387904])))
(defn- ov-let-add [] (vec (map add-let [9223372036854775807] [1])))
(defn- ov-let-mul [] (vec (map add-let [4611686018427387904] [0])))

;; ── the allocation half ────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- alloc-count [] (count-to 200000))
(defn- alloc-sum [] (sum-to 200000))

(defn- blocks-allocated
  "[the value of (f) the blocks it allocated]"
  [f]
  (vs.core/start-alloc-tracking)
  (let [r (f)
        rows (vs.core/stop-alloc-tracking)]
    [r (reduce (fn [s row] (+ s (:allocs row))) 0 rows)]))

(def alloc-bound 1000)

(deftest param-bounded-loop-runs-unboxed
  (let [[r n] (blocks-allocated alloc-count)]
    (is (= 200000 r) "count-to value")
    (is (< n alloc-bound) (str "count-to allocated " n " blocks over 200,000 iterations"))))

(deftest param-bounded-sum-runs-unboxed
  (let [[r n] (blocks-allocated alloc-sum)]
    (is (= 19999900000 r) "sum-to value")
    (is (< n alloc-bound) (str "sum-to allocated " n " blocks over 200,000 iterations"))))

;; ── the values (JVM Clojure 1.12.0, probe-long-rung-param.sh --jvm) ───────────────────────────────────────────────────────
(deftest a-long-argument
  (is (= [10 0 0 70000 499500 610 65536 2147516416] (row-long)))
  (is (= [true false true true false] (row-mutual)))
  (is (= [0 0 -3] (row-recur)))
  (is (= [21 0 196605 196608 6442450941 -6442450944 9000000000 -3] (via-long)))
  (is (= [22 1 196606 196609 6442450942 -6442450943 9000000001 -2] (via-let-long)))
  (is (= [6 3 65539 4294967297 3000000004 -2147483648] (via-add-long)))
  (is (= [12 6 131078 8589934594 6000000008 -4294967296] (via-add-let-long)))
  (is (= [22 1 196606 196609 6442450942 -6442450943 -2] (via-let-i32)))
  (is (= [12 6 131078 8589934594 -4294967296] (via-add-let-i32)))
  (is (= [5 :neg 3000000000 0 65535 :neg] (via-boxed-read)))
  (is (= ["s1" :big "s-2" "s0" :big "s2"] (via-tag)))
  (is (= [15 0 0 5000050000] (row-down-long)))
  (is (= [9 0 -12 210000 6442450941] (via-capture))))

(deftest a-long-argument-keeps-its-class
  (is (= java.lang.Long (class (first (row-long)))))
  (is (= java.lang.Long (class (nth (via-long) 6))))
  (is (= java.lang.Long (class (nth (via-let-long) 6)))))

(deftest a-non-long-number-argument
  (is (= [5 3 5.0 5.0 610.0 false] (row-double)))
  (is (= [-0.5] (row-double-step)))
  (is (= [5 55N] (row-bigint)))
  (is (= [3] (row-ratio)))
  (is (= [4.5 -1.5 6.0] (via-double)))
  (is (= [5.5 -0.5 7.0] (via-let-double)))
  (is (= [13.0 13.0 17.0 17.0] (via-mixed)))
  (is (= [2.5 :neg 7N 1/2] (via-echo-double)))
  (is (= [9N 300000000000000000000N] (via-bigint)))
  (is (= [10N 5/2] (via-let-bigint)))
  (is (= [12N 12N] (via-add-bigint)))
  (is (= ["s1.5" "s2" "s1/2"] (via-tag-non-long)))
  (is (= [12.5 15N 9/2] (row-down-other)))
  (is (= [7.5 15N] (via-capture-other))))

(deftest a-double-argument-answers-a-double
  (is (= java.lang.Double (class (first (via-double)))))
  (is (= java.lang.Double (class (first (via-let-double)))))
  (is (= java.lang.Double (class (nth (via-mixed) 0)))))

(deftest a-non-number-argument-throws-the-towers-error
  (is (thrown? ClassCastException (thr-str)))
  (is (thrown? NullPointerException (thr-nil)))
  (is (thrown? ClassCastException (thr-kw)))
  (is (thrown? NullPointerException (thr-nil-arg)))
  (is (thrown? ClassCastException (thr-let-kw)))
  (is (thrown? NullPointerException (thr-let-nil)))
  (is (thrown? ClassCastException (thr-let-str)))
  (is (thrown? NullPointerException (thr-tag-nil)))
  (is (thrown? NullPointerException (thr-down-nil)))
  (is (thrown? ClassCastException (thr-down-str))))

;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): `+ - * inc
;; dec` and unary minus on longs WRAP by default, the wasm instruction's answer, and throw ArithmeticException "long
;; overflow" (the JVM's message) only in a program compiled with --long-overflow throw. Each row below pins both: d1 is
;; the wrapped long under :wrap and the message under :throw. Before unit N every such row threw "integer overflow"
(defn- d1 [wrapped] (if (= :throw (vs.core/long-overflow-mode)) "long overflow" wrapped))
(defn- omsg [f] (try (f) (catch ArithmeticException e (ex-message e))))
(deftest an-overflow-from-a-long-argument-answers-by-mode
  (is (= (d1 [-4611686018427387904]) (omsg #(ov-scale))) "(* 2^62 3)")
  (is (= (d1 [-9223372036854775805]) (omsg #(ov-add3))) "(+ MAX 1 3)")
  (is (= (d1 [-9223372036854775805]) (omsg #(ov-add3-b))) "(+ 1 MAX 3)")
  (is (= (d1 [-4611686018427387903]) (omsg #(ov-let-scale))) "(+ (* 2^62 3) 1)")
  (is (= (d1 [6]) (omsg #(ov-let-add))) "(* (+ MAX 1 3) 2)")
  (is (= (d1 [-9223372036854775802]) (omsg #(ov-let-mul))) "(* (+ 2^62 0 3) 2)"))
