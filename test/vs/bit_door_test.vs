(ns bit-door-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; THE BIT DOOR (jit_wasm.vs w5-rung-bit-mt, VS_F3i): a bit op over an operand the rung does not class long — here an
;; `aget`'s answer, which the emitter cannot type — is emitted unboxed: the operand is held to a Long at the door (an INT32
;; box in place, anything else through the num-bnot row) and the op is one i64 instruction. These pin that the door answers
;; what the rows answer: Clojure's 64-bit values, the Long past i32, the shifts, and every exception the row throws.

(defn- caught [thunk]
  (try (do (thunk) :returned)
       (catch :default e (if (string? e) e (ex-message e)))))

(defn- arr [& xs] (let [a (make-array (count xs))] (dotimes [i (count xs)] (aset a i (nth xs i))) a))

;; each op with its first, second, or both operands read from an array — all three are door shapes
(defn- or-first [a] (bit-or (aget a 0) 1))
(defn- or-second [a] (bit-or 1 (aget a 0)))
(defn- or-both [a] (bit-or (aget a 0) (aget a 1)))
(defn- and-both [a] (bit-and (aget a 0) (aget a 1)))
(defn- xor-both [a] (bit-xor (aget a 0) (aget a 1)))
(defn- andn-both [a] (bit-and-not (aget a 0) (aget a 1)))
(defn- shl [a] (bit-shift-left (aget a 0) (aget a 1)))
(defn- shr [a] (bit-shift-right (aget a 0) (aget a 1)))
(defn- ushr [a] (unsigned-bit-shift-right (aget a 0) (aget a 1)))
(defn- bnot [a] (bit-not (aget a 0)))

(deftest the-door-answers-the-rows-values
  (testing "small Longs (an INT32 box: unboxed in place)"
    (is (= 7 (or-first (arr 6))))
    (is (= 7 (or-second (arr 6))))
    (is (= 14 (or-both (arr 12 6))))
    (is (= 4 (and-both (arr 12 6))))
    (is (= 10 (xor-both (arr 12 6))))
    (is (= 8 (andn-both (arr 12 6))))
    (is (= -13 (bnot (arr 12)))))
  (testing "negative Longs"
    (is (= -1 (or-first (arr -2))))
    (is (= -8 (and-both (arr -1 -8))))
    (is (= 0 (bnot (arr -1)))))
  (testing "a Long past i32 (the num-bnot row's arm)"
    (is (= 4294967297 (or-first (arr 4294967296))))
    (is (= 4294967296 (and-both (arr 4294967296 -1))))
    (is (= -4294967297 (bnot (arr 4294967296))))
    (is (= 9223372036854775807 (xor-both (arr -9223372036854775808 -1)))))
  (testing "shifts over 64 bits, counts mod 64"
    (is (= 4294967296 (shl (arr 1 32))))
    (is (= 2 (shl (arr 1 65))))
    (is (= -1 (shr (arr -1 10))))
    (is (= 17179869183 (ushr (arr -1 30))))
    (is (= 1 (shr (arr 4294967296 32))))))

(deftest the-door-throws-the-rows-exceptions
  (is (= "bit operation not supported for: class java.lang.Double" (caught (fn [] (or-first (arr 1.5))))))
  (is (= "bit operation not supported for: class java.lang.Double" (caught (fn [] (or-second (arr 1.5))))))
  (is (= "bit operation not supported for: class java.lang.Double" (caught (fn [] (bnot (arr 2.0))))))
  (is (str/starts-with? (caught (fn [] (or-both (arr 1 :a)))) "bit operation not supported for"))
  (is (str/starts-with? (caught (fn [] (and-both (arr "x" 1)))) "bit operation not supported for"))
  (is (= "java.lang.NullPointerException" (:vs-type (try (or-first (arr nil)) (catch :default e e))))))

;; the shape the door was built for (plb2 nqueen's masks, the b2 probe): an aget feeding a loop's accumulator, which then
;; stays an unboxed long
(defn- fold-masks [a n]
  (loop [i 0 x 0]
    (if (< i n)
      (recur (inc i) (bit-and (bit-or (bit-shift-left x 1) (aget a (bit-and i 3))) 1048575))
      x)))

(deftest a-loop-accumulator-through-the-door
  (is (= 0 (fold-masks (arr 0 0 0 0) 100)))
  (is (= 1048575 (fold-masks (arr 1 1 1 1) 100)))
  (is (= 349525 (fold-masks (arr 0 1 0 1) 20)))
  (is (= 489335 (fold-masks (arr 4294967296 1 3 7) 40))))
