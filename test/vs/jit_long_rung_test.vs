;; gaps: JIT-06 · constraints: L12/C4 (round 8, the unboxed 64-bit long rung)
(ns jit-long-rung-test
  "L12 C4 (JIT-06), the unboxed long rung: a provably-Long (and a provably-Double) let / loop local of a user namespace is computed
   on UNBOXED, natively, and boxed only where it leaves the frame's arithmetic (a call into a boxed row, a collection, a closure
   capture, the frame's result). Two halves.

   (1) ALLOCATION (load-independent, the structural half of the 3x bound): the six loops of vs/test/vs/jit_perf_bench_test.vs
   (P1-P6) at 200,000 iterations allocate a fresh box per `inc` / `+` / `*` through the checked tower today (each result past the
   65,535 raw scalars is a slab block): the blocks a loop allocates, counted by vs.core/start-alloc-tracking / stop-alloc-tracking
   (L03 C28/C31), is in the hundreds of thousands. With the rung it is the result's one box. The bound below is a fixed 1,000.

   (2) VALUES (Clojure's tower, which the rung must keep and which the committed builder already answers: these rows are green on both
   legs and are the guard the rung is held to): `+ - *` `inc` `dec` over longs are exact and a result that leaves the 64-bit range
   wraps, the wasm instruction's answer, or under --long-overflow throw throws ArithmeticException \"long overflow\" (type-system
   unit N, 2026-12-11; before it: \"integer overflow\" in every program); the unchecked-* rows wrap;
   2^53 + 1 is exact; a long meeting a Double answers a Double; a long compared with a Double compares as the tower's category rule
   (both as doubles); long `=` is exact. Expected values: JVM Clojure 1.12.0 semantics, but for the wrap (UN §2.1 D1).

   Each shape is a zero-argument private defn so it is its own frame (a rung frame is a frame with a vs.core/num-* call and no
   language-intrinsic arithmetic call)."
  (:require [clojure.test :refer [deftest is testing]]))

;; ── P1-P6 at 200,000 iterations ────────────────────────────────────────────────────────────────────────────────────────────
(defn- p1 [] (loop [i 0 acc 0] (if (< i 200000) (recur (inc i) (+ acc i)) acc)))
(defn- p2 [] (loop [i 0 acc 0] (if (< i 200000) (recur (inc i) (+ acc (* i 3))) acc)))
(defn- p3 [] (loop [i 0 a 1 b 2 c 3 d 4 acc 0] (if (< i 200000) (recur (inc i) a b c d (+ acc (+ a b c d))) acc)))
(defn- p4 [] (loop [i 0] (if (< i 200000) (recur (inc i)) i)))
(defn- p5 [] (loop [i 200000 acc 0] (if (< 0 i) (recur (dec i) (inc acc)) acc)))
(defn- p6 [] (loop [i 0 acc 0.0] (if (< i 200000) (recur (inc i) (+ acc 0.5)) acc)))

(defn- blocks-allocated
  "[the value of (f) the blocks it allocated]"
  [f]
  (vs.core/start-alloc-tracking)
  (let [r (f)
        rows (vs.core/stop-alloc-tracking)]
    [r (reduce (fn [s row] (+ s (:allocs row))) 0 rows)]))

(def alloc-bound 1000)

(deftest p1-runs-unboxed
  (let [[r n] (blocks-allocated p1)]
    (is (= 19999900000 r) "P1 value")
    (is (< n alloc-bound) (str "P1 allocated " n " blocks over 200,000 iterations"))))

(deftest p2-runs-unboxed
  (let [[r n] (blocks-allocated p2)]
    (is (= 59999700000 r) "P2 value")
    (is (< n alloc-bound) (str "P2 allocated " n " blocks over 200,000 iterations"))))

(deftest p3-runs-unboxed
  (let [[r n] (blocks-allocated p3)]
    (is (= 2000000 r) "P3 value")
    (is (< n alloc-bound) (str "P3 allocated " n " blocks over 200,000 iterations"))))

(deftest p4-runs-unboxed
  (let [[r n] (blocks-allocated p4)]
    (is (= 200000 r) "P4 value")
    (is (< n alloc-bound) (str "P4 allocated " n " blocks over 200,000 iterations"))))

(deftest p5-runs-unboxed
  (let [[r n] (blocks-allocated p5)]
    (is (= 200000 r) "P5 value")
    (is (< n alloc-bound) (str "P5 allocated " n " blocks over 200,000 iterations"))))

(deftest p6-runs-unboxed
  (let [[r n] (blocks-allocated p6)]
    (is (= 100000.0 r) "P6 value")
    (is (= java.lang.Double (class r)) "P6 is a Double")
    (is (< n alloc-bound) (str "P6 allocated " n " blocks over 200,000 iterations"))))

;; ── overflow: by the mode (the wrapped long, or the throw); the edge value is exact ───────────────────────────────────────────────────────────────
(defn- mul-2-62 [] (loop [i 0 acc 1] (if (< i 62) (recur (inc i) (* acc 2)) acc)))
(defn- ov-mul [] (loop [i 0 acc 1] (if (< i 64) (recur (inc i) (* acc 2)) acc)))
(defn- add-min [] (loop [i 0 a -1] (if (< i 63) (recur (inc i) (+ a a)) a)))
(defn- ov-add [] (loop [i 0 a 1] (if (< i 63) (recur (inc i) (+ a a)) a)))
(defn- ov-add-neg [] (loop [i 0 a -1] (if (< i 64) (recur (inc i) (+ a a)) a)))
(defn- sub-min [] (loop [i 0 a -1 b 1] (if (< i 62) (recur (inc i) (+ a a) (+ b b)) (- a b))))
(defn- ov-sub [] (loop [i 0 a -1 b 1] (if (< i 62) (recur (inc i) (+ a a) (+ b b)) (- a b b))))
(defn- ov-mul-min-neg1 [] (loop [i 0 a -1] (if (< i 63) (recur (inc i) (+ a a)) (* a -1))))
(defn- ov-mul-neg1-min [] (loop [i 0 a -1] (if (< i 63) (recur (inc i) (+ a a)) (* -1 a))))
(defn- max-long [] (loop [i 0 a 1] (if (< i 62) (recur (inc i) (+ a a)) (+ a (dec a)))))
(defn- ov-inc [] (loop [i 0 a 1] (if (< i 62) (recur (inc i) (+ a a)) (inc (+ a (dec a))))))
(defn- ov-dec [] (loop [i 0 a -1] (if (< i 63) (recur (inc i) (+ a a)) (dec a))))

(deftest checked-long-edges-are-exact
  (is (= 4611686018427387904 (mul-2-62)))
  (is (= -9223372036854775808 (add-min)))
  (is (= -9223372036854775808 (sub-min)))
  (is (= 9223372036854775807 (max-long))))

;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): `+ - * inc
;; dec` and unary minus on longs WRAP by default, the wasm instruction's answer, and throw ArithmeticException "long
;; overflow" (the JVM's message) only in a program compiled with --long-overflow throw. Each row below pins both: d1 is
;; the wrapped long under :wrap and the message under :throw. Before unit N every such row threw "integer overflow"
(defn- d1 [wrapped] (if (= :throw (vs.core/long-overflow-mode)) "long overflow" wrapped))
(defn- omsg [f] (try (f) (catch ArithmeticException e (ex-message e))))
(deftest long-overflow-answers-by-mode
  (doseq [[nm f wrapped] [["* acc 2" ov-mul 0] ["+ a a" ov-add -9223372036854775808] ["+ a a (negative)" ov-add-neg 0]
                          ["- a b b" ov-sub 4611686018427387904] ["* MIN -1" ov-mul-min-neg1 -9223372036854775808]
                          ["* -1 MIN" ov-mul-neg1-min -9223372036854775808] ["inc MAX" ov-inc -9223372036854775808]
                          ["dec MIN" ov-dec 9223372036854775807]]]
    (is (= (d1 wrapped) (omsg f)) nm)))

;; ── the unchecked-* rows wrap ──────────────────────────────────────────────────────────────────────────────────────────────
(defn- u-add [] (loop [i 0 a 1] (if (< i 62) (recur (inc i) (+ a a)) (unchecked-add (+ a (dec a)) 1))))
(defn- u-mul [] (loop [i 0 a 1] (if (< i 62) (recur (inc i) (+ a a)) (unchecked-multiply a 4))))
(defn- u-sub [] (loop [i 0 a -1] (if (< i 63) (recur (inc i) (+ a a)) (unchecked-subtract a 1))))
(defn- u-inc [] (loop [i 0 a 1] (if (< i 62) (recur (inc i) (+ a a)) (unchecked-inc (+ a (dec a))))))
(defn- u-dec [] (loop [i 0 a -1] (if (< i 63) (recur (inc i) (+ a a)) (unchecked-dec a))))

(deftest unchecked-rows-wrap
  (is (= -9223372036854775808 (u-add)))
  (is (= 0 (u-mul)))
  (is (= 9223372036854775807 (u-sub)))
  (is (= -9223372036854775808 (u-inc)))
  (is (= 9223372036854775807 (u-dec))))

;; ── exactness past 2^53 and across the i32 box boundary ────────────────────────────────────────────────────────────────────
(defn- exact-2-53 [] (loop [i 0 a 1] (if (< i 53) (recur (inc i) (+ a a)) (+ a 1))))
(defn- i32-plus [] (loop [i 0 a 1] (if (< i 31) (recur (inc i) (+ a a)) a)))
(defn- i32-min [] (loop [i 0 a -1] (if (< i 31) (recur (inc i) (+ a a)) a)))
(defn- i32-min-1 [] (loop [i 0 a -1] (if (< i 31) (recur (inc i) (+ a a)) (dec a))))

;; a long literal past i32 is (vs.core/rt-lng-bits hi lo): the rung folds it to one i64 constant
(defn- big-lit-sum [] (loop [i 0 acc 0] (if (< i 10) (recur (inc i) (+ acc 3000000000)) acc)))
(defn- big-lit-neg [] (let [a -3000000000 b (* a 3)] [(+ b a) (if (< a 0) :neg :pos)]))
(defn- big-lit-cmp [] (let [n 5000000000 m (+ n 1)] [(if (< n m) :lt :ge) (if (= n 5000000000) :eq :ne)]))
(defn- big-lit-edge [] (let [a 4611686018427387904] (+ a (dec a))))
(defn- big-lit-min [] (let [a -4611686018427387904] (+ a a)))
(defn- ov-big-lit [] (let [a 4611686018427387904] (+ a a)))

(deftest long-literals-past-i32
  (is (= 30000000000 (big-lit-sum)))
  (is (= [-12000000000 :neg] (big-lit-neg)))
  (is (= [:lt :eq] (big-lit-cmp)))
  (is (= 9223372036854775807 (big-lit-edge)))
  (is (= -9223372036854775808 (big-lit-min)))
  (is (= (d1 -9223372036854775808) (omsg ov-big-lit))))

(deftest long-values-are-exact
  (is (= 9007199254740993 (exact-2-53)))
  (is (= java.lang.Long (class (exact-2-53))))
  (is (= 2147483648 (i32-plus)))
  (is (= -2147483648 (i32-min)))
  (is (= -2147483649 (i32-min-1)))
  (is (= java.lang.Long (class (i32-plus)))))

;; ── a long meeting a Double: Clojure's promotion; the comparison and predicate rows ────────────────────────────────────────
(defn- mix-acc-dbl [] (loop [i 0 acc 0.0] (if (< i 4) (recur (inc i) (+ acc 1)) acc)))
(defn- mix-acc-lng [] (loop [i 0 acc 0] (if (< i 4) (recur (inc i) (+ acc 0.5)) acc)))
(defn- mix-mul [] (let [a 2 b 0.5] (* a b)))
(defn- mix-sub [] (let [a 1 b 2.5] (- a b)))
(defn- cmp-mixed [] (let [a 1 b 1.5 c 2] [(if (< a b) :lt :ge) (if (< c b) :lt :ge) (if (> c b) :gt :le) (if (>= a b) :ge :lt)]))
(defn- cmp-long [] (let [a 3 b 3] [(if (= a b) :eq :ne) (if (not= a b) :ne :eq) (if (<= a b) :le :gt) (if (> a b) :gt :le)]))
(defn- preds [] (let [z 0.0 p 0.5 n -0.5 nz -0.0 o -3 e 4]
                  [(if (zero? z) 1 0) (if (zero? nz) 1 0) (if (pos? p) 1 0) (if (neg? n) 1 0) (if (neg? nz) 1 0)
                   (if (odd? o) 1 0) (if (even? e) 1 0) (if (even? o) 1 0)]))

(deftest long-and-double-promote-as-clojure-does
  (is (= 4.0 (mix-acc-dbl)))
  (is (= java.lang.Double (class (mix-acc-dbl))))
  (is (= 2.0 (mix-acc-lng)))
  (is (= java.lang.Double (class (mix-acc-lng))))
  (is (= 1.0 (mix-mul)))
  (is (= java.lang.Double (class (mix-mul))))
  (is (= -1.5 (mix-sub))))

(deftest compare-and-predicate-rows
  (is (= [:lt :ge :gt :lt] (cmp-mixed)))
  (is (= [:eq :eq :le :le] (cmp-long)))
  (is (= [1 1 1 1 0 1 1 0] (preds))))

;; ── the rung's edges: a call into a boxed row, a collection, a closure capture, a non-rung operand ─────────────────────────
;; (no host-typed let / loop binding in these shapes: the shape frames themselves hold nothing, so each also runs as a plain program)
(defn- call-it [f] (f))
(defn- edge-str [] (let [a 40 b (+ a 2)] (str a "-" b)))
(defn- edge-vec [] (let [i 3] (conj [] (* i 1000000000000))))
(defn- edge-lit [] (let [a 5] [a (inc a)]))
(defn- edge-clo [] (let [a 41 b (inc a)] (call-it (fn [] (+ a b)))))
(defn- edge-clo-dbl [] (let [a 0.5 b (* a 2)] (call-it (fn [] (* a b 4)))))
(defn- count-to [n] (loop [i 0] (if (< i n) (recur (inc i)) i)))
(defn- edge-boxed-bound [] [(count-to 10) (count-to 0) (count-to 70000)])

(deftest rung-edges-box-and-answer-clojures-values
  (is (= "40-42" (edge-str)))
  (is (= [3000000000000] (edge-vec)))
  (is (= [5 6] (edge-lit)))
  (is (= 83 (edge-clo)))
  (is (= 2.0 (edge-clo-dbl)))
  (is (= [10 0 70000] (edge-boxed-bound))))
