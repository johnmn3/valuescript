(ns vs-hot-path.rung-bit-ops-test
  "THE BIT OPS IN THE RUNG (L20 C7): bit-and bit-or bit-xor bit-and-not bit-not bit-shift-left bit-shift-right and
   unsigned-bit-shift-right over two proven longs are one i64 instruction each, answering Clojure's long ops exactly: a
   shift count taken mod 64 as the JVM's long shifts take it, unsigned-bit-shift-right zero-filling, a Double operand
   refused as the call refuses it. Each op is read in a let-bound init (a consumed position: the parameters are guarded
   and unboxed) and in a loop's recur feed. The expected values are the JVM's, run on Clojure 1.12.0 (every one; the Double refusals IllegalArgumentException).

   MEASURED before (unit 7's gen-2 df1ca987, a defn's loop, per iteration): + 9 ns, bit-and 204 ns and 32 B kept,
   unsigned-bit-shift-right 411 ns, (bit-and x 0xFFFFFFFF) 534 ns and 62 B — each op a call of its num-* row over boxes.
   The values were right; this file pins them for the inline ops."
  (:require [clojure.test :refer [deftest is]]))

(defn r-and [a b] (let [r (bit-and a b)] r))
(defn r-or [a b] (let [r (bit-or a b)] r))
(defn r-xor [a b] (let [r (bit-xor a b)] r))
(defn r-andn [a b] (let [r (bit-and-not a b)] r))
(defn r-not [a] (let [r (bit-not a)] r))
(defn r-shl [a n] (let [r (bit-shift-left a n)] r))
(defn r-shr [a n] (let [r (bit-shift-right a n)] r))
(defn r-ushr [a n] (let [r (unsigned-bit-shift-right a n)] r))
;; eve.slab-io's address arithmetic (eve's adapters/slab-io/vs addr): a slab-qualified offset's class in its top 3 bits
(defn r-addr [h off f] (let [a (+ h (* 8 (unsigned-bit-shift-right (bit-and off 0xFFFFFFFF) 29)))] (+ a f)))
(defn r-loop-xor [n] (loop [i 0 h 0] (if (< i n) (recur (inc i) (bit-xor (bit-shift-left h 5) (bit-and i 0xFF))) h)))
(defn r-loop-ushr [x n] (loop [i 0 v x] (if (< i n) (recur (inc i) (unsigned-bit-shift-right v 1)) v)))
(defn r-low-zero? [a] (let [z (if (zero? (bit-and a 3)) 1 0)] z))

(deftest the-two-operand-ops
  (is (= 4294967295 (r-and -1 0xFFFFFFFF)))
  (is (= 2 (r-and 6 3)))
  (is (= 15 (r-or 12 3)))
  (is (= 6 (r-xor 5 3)))
  (is (= -1 (r-xor 0 -1)))
  (is (= 5 (r-andn 7 2)))
  (is (= -6 (r-not 5)))
  (is (= 0 (r-not -1))))

(deftest the-shifts
  (is (= 1099511627776 (r-shl 1 40)))
  (is (= -9223372036854775808 (r-shl 1 63)))
  (is (= 1 (r-shl 1 64)))
  (is (= -9223372036854775808 (r-shl 3 -1)))
  (is (= -4 (r-shr -16 2)))
  (is (= -1 (r-shr -1 63)))
  (is (= 9223372036854775804 (r-ushr -8 1)))
  (is (= 15 (r-ushr -1 60)))
  (is (= 1 (r-ushr -1 63))))

(deftest in-loops-and-tests
  (is (= 1056 (r-addr 1000 -1 0)))
  (is (= 1004 (r-addr 1000 3 4)))
  (is (= 1010 (r-addr 1000 0x20000001 2)))
  (is (= 34 (r-loop-xor 3)))
  (is (= 4611686018427387903 (r-loop-ushr -1 2)))
  (is (= 1 (r-low-zero? 8)))
  (is (= 0 (r-low-zero? 9))))

(deftest a-double-operand-is-refused
  (is (thrown? Exception (r-and 1.5 1)))
  (is (thrown? Exception (r-shl 1.5 2))))
