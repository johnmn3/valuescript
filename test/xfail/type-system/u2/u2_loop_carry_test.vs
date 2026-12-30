;; vs-test-timeout: 600
;; gaps: TS-U2.2 TS-U2.3
(ns u2-loop-carry-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.2 (b), THE GUARDED CARRY): a long or a Double
   carried by a loop stays an i64 / f64 local past 65,535 and past i32, even when its feed reads a value the table types
   `any` (an element read from a vector). The `any` operand is unboxed by the table's :unbox behind a guard, and on
   anything else the loop leaves to its boxed copy (T1's bail entry). Each allocation row runs the loop at n = 100,000
   and at 200,000, after one warm run. The 100,000 extra iterations, every index past 65,535, may grow the allocated
   blocks by at most 4 (vs.memstat laps; a fixed cost cancels, as d2_stream_alloc_test.vs's per-line does). A boxed
   carry grows them by about 100,000.
   Red today: T1 (jit_wasm.vs w5-t1-plan) covers one long carry fed by + or -, with x a Long in i32. A Long past i32
   bails; a Double carry, two carries, a multiply feed and the type table's slot facts are not served.
   vec-nth, double-add and closure-call are test/perf/scoreboard/prim_rows.clj's rows verbatim. The last two are at or
   under the JVM since 2026-12-02 (GEOMEAN-LEVERS §2), and are pinned here so the table read does not regress them."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(def n 100000)

(defn- blocks [lap] (reduce + (subvec lap 0 15)))

(defn- grown
  "blocks allocated by (f (* 2 n)) less those by (f n), after one warm run: the allocation that grows with the
   iterations. The laps are read symmetrically, so each lap carries the same receipt cost"
  [f]
  (f n)
  (m/lap!)
  (f n)
  (let [l1 (m/lap!)]
    (f (* 2 n))
    (let [l2 (m/lap!)]
      (- (blocks l2) (blocks l1)))))

(def v (vec (range 1000)))                          ;; raw scalars, the row's vector
(def v1 (vec (range 1 1001)))                       ;; no zero, for the product
(def vbig (vec (repeat 1000 3000000000)))           ;; LONG blocks: every element past i32
(def dv (vec (map (fn [k] (+ k 0.5)) (range 1000)))) ;; FLOAT64 blocks

(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn double-add [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x 1.5)) x)))
(defn closure-call [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc))))

;; T1 refuses these today (VS_RUNG=why: `T1-OFF … no-acc` for two slab-offset bindings; a feed that is not + or -)
(defn two-carries [n v]
  (loop [i 0 a 0 b 0]
    (if (< i n) (recur (inc i) (+ a (nth v (rem i 1000))) (- b (nth v (rem (+ i 7) 1000)))) [a b])))
(defn mulmod-any [n v]
  (loop [i 0 acc 1] (if (< i n) (recur (inc i) (rem (* acc (nth v (rem i 1000))) 1000003)) acc)))
(defn mulmod-hinted [n v]   ;; the same loop with the element held to a long by hand (F3f's long binding edge): the reference
  (loop [i 0 acc 1] (if (< i n) (recur (inc i) (rem (* acc (long (nth v (rem i 1000)))) 1000003)) acc)))
(defn dsum [n dv] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (nth dv (rem i 1000)))) x)))

(defn ^:unboxed usum [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))

(deftest vec-nth-carry-allocates-nothing-per-iteration
  (is (= 49950000 (vec-nth n v)))
  (is (= java.lang.Long (class (vec-nth n v))))
  (is (<= (grown (fn [k] (vec-nth k v))) 4)))

(deftest a-long-past-i32-stays-an-i64
  (is (= 300000000000000 (vec-nth n vbig)))
  (is (= java.lang.Long (class (vec-nth n vbig))))
  (is (<= (grown (fn [k] (vec-nth k vbig))) 4)))

(deftest two-carries-in-one-loop
  (is (= [49950000 -49950000] (two-carries n v)))
  (is (<= (grown (fn [k] (two-carries k v))) 4)))

(deftest a-multiply-mod-carry
  (is (= (mulmod-hinted n v1) (mulmod-any n v1)))
  (is (= (mulmod-hinted 1000 v1) (mulmod-any 1000 v1)))
  (is (<= (grown (fn [k] (mulmod-any k v1))) 4)))

(deftest a-double-carry-over-any-reads
  (is (= 5.0E7 (dsum n dv)))                ;; every partial sum a multiple of 0.5 below 2^52: exact in any order
  (is (= java.lang.Double (class (dsum n dv))))
  (is (<= (grown (fn [k] (dsum k dv))) 4)))

(deftest double-add-and-closure-call-stay-free
  (is (= 150000.0 (double-add n)))
  (is (<= (grown double-add) 4))
  (is (= 5000650000 (closure-call n 7)))
  (is (<= (grown (fn [k] (closure-call k 7))) 4)))

(deftest a-double-mid-stream-still-bails-correctly
  (testing "the guard fails at the Double: the boxed copy answers Clojure's sum, a Double from there on"
    (is (= 11.5 (vec-nth 5 [1 2 1.5 3 4])))
    (is (= java.lang.Double (class (vec-nth 5 [1 2 1.5 3 4])))))
  (testing "a long carry meeting a Long past i32 after small ones stays exact"
    (is (= 3000000003 (vec-nth 3 [1 3000000000 2])))))

(deftest unboxed-claim-holds
  (is (= 49950000 (usum n v)))
  (is (<= (grown (fn [k] (usum k v))) 4)))

;; ── second wave, 2026-12-18 (parked, not run): THE OUTER OP, jit_wasm.vs w5-t1-over-d / w5-emit-t1-over ──────────────
;; a-multiply-mod-carry above is the fast arm's row. These are the slow arm's: the feed's boxed value is the outer row's
;; answer over the inner row's answer and k, so a loop that leaves for its boxed copy answers what the boxed loop
;; answers from that iteration on. Each reference is the same fold through `reduce`, whose step is no loop feed
(defn mulmod-k [n v k] (loop [i 0 acc 1] (if (< i n) (recur (inc i) (rem (* acc (nth v (rem i 1000))) k)) acc)))
(defn mulmod-ref [n v k] (reduce (fn [acc i] (rem (* acc (nth v (rem i 1000))) k)) 1 (range n)))
(defn addquot-any [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (quot (+ acc (nth v (rem i 1000))) 3)) acc)))
(defn addquot-ref [n v] (reduce (fn [acc i] (quot (+ acc (nth v (rem i 1000))) 3)) 0 (range n)))
(defn submod-any [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (mod (- acc (nth v (rem i 1000))) 7)) acc)))
(defn submod-ref [n v] (reduce (fn [acc i] (mod (- acc (nth v (rem i 1000))) 7)) 0 (range n)))

(deftest the-outer-op-leaves-for-the-boxed-answer
  (testing "a Double mid-stream: the outer row over the inner row's Double, then the boxed loop"
    (is (= (mulmod-ref 5 [2 3 1.5 4 5] 1000003) (mulmod-k 5 [2 3 1.5 4 5] 1000003)))
    (is (= (class (mulmod-ref 5 [2 3 1.5 4 5] 1000003)) (class (mulmod-k 5 [2 3 1.5 4 5] 1000003))))
    (is (= (mulmod-ref 5 [2 3 1.5 4 5] 1000003) (mulmod-any 5 [2 3 1.5 4 5]))))
  (testing "a Long past i32 stays in the rung copy and answers the same"
    (is (= (mulmod-ref 4 [2 3000000000 5 7] 1000003) (mulmod-any 4 [2 3000000000 5 7]))))
  (testing "a zero divisor is the row's Divide by zero"
    (is (thrown? ArithmeticException (mulmod-k 3 [2 3 4] 0)))))

(deftest quot-and-mod-feeds-over-the-door
  (is (= (addquot-ref n v) (addquot-any n v)))
  (is (= (submod-ref n v) (submod-any n v)))
  (is (= (addquot-ref 5 [2 3 1.5 4 5]) (addquot-any 5 [2 3 1.5 4 5])))
  (is (= (submod-ref 5 [2 3 1.5 4 5]) (submod-any 5 [2 3 1.5 4 5])))
  (is (<= (grown (fn [k] (addquot-any k v))) 4))
  (is (<= (grown (fn [k] (submod-any k v))) 4)))
