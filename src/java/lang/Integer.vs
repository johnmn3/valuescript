(ns java.lang.Integer
  "java.lang.Integer — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). An int collapses into java.lang.Long (vs.interop/class-name-of: every
   ValueScript integer is a Long); the statics keep the JDK's 32-bit grammar, range and messages." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]))

(def MIN_VALUE -2147483648)
(def MAX_VALUE 2147483647)
(def SIZE 32)
(def BYTES 4)
;; Long/TYPE and its kin: the primitive class (Clojure's `(make-array Long/TYPE 2 3)` reads the name to pick the array's kind; L09 C11)
(def TYPE (i/class-for "int"))

;; the limits as limbs (hi 0): MAX_VALUE = 2^31 - 1, |MIN_VALUE| = 2^31
(def pos-lo 2147483647)
(def neg-lo 2147483648)

(defn parseInt
  "Integer.parseInt(s) / (s, radix): NumberFormatException \"For input string: …\" on a malformed or
   out-of-range string"
  ([s] (n/parse-integral! s 10 0 pos-lo 0 neg-lo))
  ([s radix] (n/parse-integral! s radix 0 pos-lo 0 neg-lo)))

(defn valueOf
  "Integer.valueOf(String) / (String, radix) / (int)"
  ([x] (if (number? x) x (parseInt x)))
  ([s radix] (parseInt s radix)))

(defn decode
  "Integer.decode: 0x / 0X / # hex, a leading 0 octal, else decimal, with an optional sign in front"
  [nm]
  (n/decode-integral! nm 0 pos-lo 0 neg-lo))

(defn toString
  "Integer.toString(int) / (int, radix)"
  ([x] (n/integral->string (n/number-arg! x) 10))
  ([x radix] (n/integral->string (n/number-arg! x) radix)))

(defn toHexString [x] (n/unsigned->string (n/number-arg! x) 32 16))
(defn toOctalString [x] (n/unsigned->string (n/number-arg! x) 32 8))
(defn toBinaryString [x] (n/unsigned->string (n/number-arg! x) 32 2))
(defn toUnsignedString
  ([x] (n/unsigned->string (n/number-arg! x) 32 10))
  ([x radix] (n/unsigned->string (n/number-arg! x) 32 (if (or (< radix 2) (> radix 36)) 10 radix))))

(defn compare [x y] (cond (< x y) -1 (> x y) 1 :else 0))
(defn signum [x] (cond (< x 0) -1 (> x 0) 1 :else 0))
(defn hashCode [x] (n/wrap-bits x 32))
(defn sum [a b] (n/wrap-bits (+ a b) 32))
(defn max [a b] (if (>= a b) a b))
(defn min [a b] (if (<= a b) a b))

(defn bitCount
  "Integer.bitCount: the one-bits of the int's 32-bit two's complement"
  [x]
  (loop [v (n/unsigned->string x 32 2) k 0 c 0]
    (if (= k (count v)) c (recur v (+ k 1) (if (= (subs v k (+ k 1)) "1") (+ c 1) c)))))

(i/register-class! "java.lang.Integer"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn [x] (if (string? x) (parseInt x) (n/number-arg! x)))})
