(ns pkt-int-min-literal-test
  "The least i32 as a literal. The reader asked \"past i32?\" of an integer token's magnitude, so `-2147483648` — an
   i32 whose magnitude is 2^31 — took the Long token (a FLOAT64 block in i32 range), which the literal's kind read as
   a float: the compiler emitted the Double -2.147483648E9 for it. MEASURED 2026-12-19 on pair a110cc08e1293196:
   `(bit-and -2147483648 -1)` threw \"bit operation not supported for: class java.lang.Double\" and
   `(= -2147483648 (- -2147483647 1))` was false. reader.vs past-i32? asks the signed value."
  (:require [clojure.test :refer [deftest is]]))

(defn least [] -2147483648)
(defn least-hex [] -0x80000000)
(defn least-radix [] -2r10000000000000000000000000000000)
(defn least-octal [] -020000000000)

(deftest the-least-i32-is-a-long
  (is (= Long (class (least))))
  (is (= (- -2147483647 1) (least)))
  (is (= "-2147483648" (str (least))))
  (is (= -2147483648 (bit-and (least) -1)))
  (is (= -2147483643 (bit-or (least) 5)))
  (is (= 1 (unsigned-bit-shift-right (bit-and (least) 0xFFFFFFFF) 31))))

(deftest every-radix-reads-it-the-same
  (is (= (least) (least-hex)))
  (is (= (least) (least-radix)))
  (is (= (least) (least-octal)))
  (is (= Long (class (least-hex)))))

(deftest its-neighbours-are-longs-too
  (is (= Long (class -2147483649)))
  (is (= Long (class 2147483648)))
  (is (= -2147483649 (dec (least))))
  (is (= 2147483648 (- (least)))))
