;; t1_raw_carry_test.vs — T1 (docs/perf-research/GEOMEAN-LEVERS.md §4.1, "numbers stay raw across loop carries"): the
;; answers a loop's accumulator must give when one operand of its `+` is a call the rung does not class — `(nth v i)`,
;; `(get m k)`, `(:a r)`, a protocol method, `@a`. Today such an accumulator is boxed every iteration; T1 keeps it a raw
;; long behind a run-time guard and leaves to the boxed loop when the operand is not a long. Whatever the emitter does,
;; the answers are Clojure's: a sum of longs is a Long (past 65,535 and past i32 alike), a Double operand anywhere makes
;; the sum a Double from there on, a BigInt operand a BigInt, a long overflow answers as `+` does (it wraps, or throws
;; "long overflow" under --long-overflow throw: type-system unit N), and
;; a nil operand throws NullPointerException as `(+ 1 nil)` does. The shapes are the bench rows' own
;; (bench/perfc/prof_rows.clj vec-nth, map-get-int, kw-lookup, record-field, protocol-mono, protocol-bi).
(ns t1-raw-carry-test
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))
(defrecord R [a b])

(defn- vec-sum [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v i))) acc)))
(defn- vec-sum-rem [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i (count v))))) acc)))
(defn- vec-diff [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (- acc (nth v i))) acc)))
(defn- map-sum [m n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m i))) acc)))
(defn- kw-sum [m n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn- rec-sum [r n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn- proto-mono [t n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc)))
(defn- proto-bi [a b n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc)))
(defn- deref-sum [a n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc @a)) acc)))

(deftest small-longs-sum-to-a-long
  (let [v (vec (range 100))]
    (is (= 4950 (vec-sum v 100)))
    (is (= java.lang.Long (class (vec-sum v 100))))
    (is (= 0 (vec-sum v 0)))
    (is (= -4950 (vec-diff v 100)))))

(deftest a-sum-past-65535-stays-exact
  (let [v (vec (range 1000))]
    (is (= 499500 (vec-sum v 1000)))
    (is (= 4995000 (vec-sum-rem v 10000)))
    (is (= java.lang.Long (class (vec-sum-rem v 10000))))))

(deftest elements-past-65535-and-past-i32
  (is (= 200000 (vec-sum [70000 65536 64464] 3)))
  (is (= 9000000000 (vec-sum [3000000000 3000000000 3000000000] 3)))
  (is (= java.lang.Long (class (vec-sum [3000000000 3000000000 3000000000] 3))))
  (is (= -2147483649 (vec-sum [-2147483648 -1] 2)))
  (is (= 4294967296 (vec-sum [2147483647 2147483647 2] 3))))

(deftest a-double-makes-the-sum-a-double
  (testing "a Double in the middle: the sum is a Double from there on, later longs included"
    (is (= 11.5 (vec-sum [1 2 1.5 3 4] 5)))
    (is (= java.lang.Double (class (vec-sum [1 2 1.5 3 4] 5)))))
  (testing "a Double first, and a Double last"
    (is (= 6.5 (vec-sum [0.5 2 4] 3)))
    (is (= 6.5 (vec-sum [2 4 0.5] 3)))
    (is (= java.lang.Double (class (vec-sum [2 4 0.5] 3)))))
  (testing "an integral Double is still a Double"
    (is (= java.lang.Double (class (vec-sum [1 2.0 3] 3))))
    (is (= 6.0 (vec-sum [1 2.0 3] 3))))
  (testing "the next call starts over: longs answer a Long after a Double call"
    (is (= java.lang.Double (class (vec-sum [1 1.5] 2))))
    (is (= java.lang.Long (class (vec-sum [1 2] 2))))
    (is (= 3 (vec-sum [1 2] 2))))
  (testing "a difference"
    (is (= -3.5 (vec-diff [1 2.5] 2)))))

(deftest a-bigint-makes-the-sum-a-bigint
  (is (= 15N (vec-sum [1 2 3N 4 5] 5))))

;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): `+ - * inc
;; dec` and unary minus on longs WRAP by default, the wasm instruction's answer, and throw ArithmeticException "long
;; overflow" (the JVM's message) only in a program compiled with --long-overflow throw. Each row below pins both: d1 is
;; the wrapped long under :wrap and the message under :throw. Before unit N every such row threw "integer overflow"
(defn- d1 [wrapped] (if (= :throw (vs.core/long-overflow-mode)) "long overflow" wrapped))
(defn- omsg [f] (try (f) (catch ArithmeticException e (ex-message e))))
(deftest a-long-overflow-answers-as-plus-does
  (is (= (d1 -9223372036854775808) (omsg #(vec-sum [9223372036854775807 1] 2))))
  (is (= (d1 -9223372036854775808) (omsg #(vec-sum [1 9223372036854775807] 2))))
  (is (= (d1 9223372036854775807) (omsg #(vec-diff [2 9223372036854775807] 2))) "0 - 2 - MAX wraps to MAX")
  (is (= (d1 -9223372036854775808) (omsg #(vec-sum [4611686018427387904 4611686018427387904] 2)))))

(deftest nil-throws-as-before
  (is (thrown? NullPointerException (vec-sum [1 nil 3] 3)))
  (is (thrown? NullPointerException (vec-sum [nil] 1)))
  (is (thrown? NullPointerException (map-sum {0 1} 2))))

(deftest map-keyword-and-record-reads
  (let [m (zipmap (range 1000) (range 1000))]
    (is (= 499500 (map-sum m 1000)))
    (is (= java.lang.Long (class (map-sum m 1000)))))
  (is (= 3.0 (map-sum {0 1 1 0.5 2 1.5} 3)))
  (is (= 70000 (kw-sum {:b 7} 10000)))
  (is (= 7500.0 (kw-sum {:b 0.75} 10000)))
  (is (= 300000 (rec-sum (->R 3 4) 100000)))
  (is (= java.lang.Double (class (rec-sum (->R 2.5 4) 3)))))

(deftest protocol-and-deref-reads
  (is (= (+ 4950 300) (proto-mono (T1. 3) 100)))
  (is (= java.lang.Long (class (proto-mono (T1. 3) 100))))
  (is (= 499000.5 (proto-mono (T1. 0.5) 999)))
  (is (= 4950 (proto-bi (T1. 3) (T2. 3) 100)))
  (is (= 70000 (deref-sum (atom 7) 10000)))
  (is (= 1.5 (deref-sum (atom 0.5) 3)))
  (is (thrown? NullPointerException (deref-sum (atom nil) 1))))

;; THE CALL EDGE, EITHER SIDE (jit_wasm.vs w5-t1-x-idx, 2026-12-03): `(+ x acc)` is admitted as `(+ acc x)` is — the same
;; answers, Clojure's, whichever side the accumulator is written on
(defn- vec-sum-flip [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ (nth v i) acc)) acc)))
(defn- proto-flip [t n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ (pm t i) acc)) acc)))
(defn- deref-flip [a n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ @a acc)) acc)))

(deftest the-accumulator-on-either-side
  (let [v (vec (range 100000))]
    (is (= 4999950000 (vec-sum-flip v 100000)))
    (is (= java.lang.Long (class (vec-sum-flip v 100000)))))
  (is (= 2.5 (vec-sum-flip [1 0.5 1] 3)))
  (is (= (+ 4950 300) (proto-flip (T1. 3) 100)))
  (is (= 70000 (deref-flip (atom 7) 10000)))
  (is (thrown? NullPointerException (deref-flip (atom nil) 1)))
  ;; restated for both overflow modes as the a-long-overflow-answers-as-plus-does rows are (unit N;
  ;; main 3944e70b759 missed this row, so under the default wrap it expected a throw)
  (is (= (d1 -9223372036854775808) (omsg #(vec-sum-flip [9223372036854775807 1] 2)))))
