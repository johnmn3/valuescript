(ns java.lang.Long
  "java.lang.Long — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A ValueScript integer is a java.lang.Long (vs.interop/class-name-of).
   Parsing follows the JDK's grammar and messages exactly (java.lang.Number's exact two-limb parser), and a value
   is its long exactly (unit N: until then a value past 2^53 was the nearest double, as a literal read)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]
            [java.lang.Double :as dbl]))

;; the bounds as Longs of their exact values (UP1 A2: program-runtime.wat LONG boxes, by their bits — until unit N a
;; java.* namespace read an integer literal past 2^53 as its nearest double)
(def MIN_VALUE (vs.core/rt-lng-bits -2147483648 0))
(def MAX_VALUE (vs.core/rt-lng-bits 2147483647 -1))
(def SIZE 64)
(def BYTES 8)
;; Long/TYPE and its kin: the primitive class (Clojure's `(make-array Long/TYPE 2 3)` reads the name to pick the array's kind; L09 C11)
(def TYPE (i/class-for "long"))

;; the limits as limbs: MAX_VALUE = (2^31 - 1) * 2^32 + (2^32 - 1), |MIN_VALUE| = 2^31 * 2^32
(def pos-hi 2147483647)
(def pos-lo 4294967295)
(def neg-hi 2147483648)
(def neg-lo 0)

(defn parseLong
  "Long.parseLong(s) / (s, radix): NumberFormatException \"For input string: …\" on a malformed or
   out-of-range string"
  ([s] (n/parse-integral! s 10 pos-hi pos-lo neg-hi neg-lo))
  ([s radix] (n/parse-integral! s radix pos-hi pos-lo neg-hi neg-lo)))

(defn valueOf
  "Long.valueOf(String) / (String, radix) / (long)"
  ([x] (if (number? x) x (parseLong x)))
  ([s radix] (parseLong s radix)))

(defn decode
  "Long.decode: 0x / 0X / # hex, a leading 0 octal, else decimal, with an optional sign in front"
  [nm]
  (n/decode-integral! nm pos-hi pos-lo neg-hi neg-lo))

(defn toString
  "Long.toString(long) / (long, radix)"
  ([x] (n/integral->string (n/number-arg! x) 10))
  ([x radix] (n/integral->string (n/number-arg! x) radix)))

(defn toHexString [x] (n/unsigned->string (n/number-arg! x) 64 16))
(defn toOctalString [x] (n/unsigned->string (n/number-arg! x) 64 8))
(defn toBinaryString [x] (n/unsigned->string (n/number-arg! x) 64 2))
(defn toUnsignedString
  ([x] (n/unsigned->string (n/number-arg! x) 64 10))
  ([x radix] (n/unsigned->string (n/number-arg! x) 64 (if (or (< radix 2) (> radix 36)) 10 radix))))

(defn compare-longs
  "Long.compare: -1, 0 or 1 (a helper of its own name: a shim's defn of a core name is a Java static only)"
  [x y]
  (cond (< x y) -1 (> x y) 1 :else 0))

(defn compare [x y] (compare-longs x y))

(defn signum [x] (cond (< x 0) -1 (> x 0) 1 :else 0))

(defn hashCode
  "Long.hashCode(long): (int) (value ^ (value >>> 32))"
  [x]
  (let [[hi lo] (n/split64 x)] (unchecked-int (bit-xor hi lo))))

;; ── bit twiddling, on the two 32-bit limbs of n/split64 (hi signed, lo in [0, 2^32): every step stays under 2^53) ──
;; test.check's generators.cljc (:clj arm) names the two: shrink-long's size is `(- 64 (Long/numberOfLeadingZeros (Math/abs x)))`
;; and fifty-two-bit-reverse is `(-> n (Long/reverse) (unsigned-bit-shift-right 12))`.
(defn -unsigned32
  "the limb h (a signed 32-bit value) as its unsigned reading, in [0, 2^32)"
  [h]
  (if (< h 0) (+ h 4294967296) h))

(defn -reverse32
  "the 32-bit unsigned value u with its bits in reverse order"
  [u]
  (loop [k 0 u u r 0]
    (if (= k 32) r (recur (+ k 1) (quot u 2) (+ (* r 2) (- u (* 2 (quot u 2))))))))

(defn numberOfLeadingZeros
  "Long.numberOfLeadingZeros(long): the zero bits before the highest one bit of the 64-bit two's complement — 64 for 0,
   0 for any negative"
  [x]
  (let [[hi lo] (n/split64 (n/number-arg! x))
        uh (-unsigned32 hi)
        u (if (= uh 0) lo uh)]
    (loop [k (if (= uh 0) 32 0) p 2147483648]
      (if (or (= k 64) (>= u p)) k (recur (+ k 1) (quot p 2))))))

;; the 1BRC SWAR scan's byte index of the lowest set bit is (Long/numberOfTrailingZeros t) / 8 (perf-1brc-emitter E4): on a long
;; operand in a rung frame each of the three bit counts is its one wasm instruction (jit_wasm.vs THE BIT COUNTS IN THE RUNG, which
;; names the call); here, the boxed path, over the limbs. Each keeps its loop in its own body: THE INLINER (program_runtime.vs)
;; replaces a call of a small loop-free defn with the body, and the rung then never sees the call — MEASURED, a first version over
;; loop helpers: the call was gone from scan-rows (the helper's own call stood in its place) and the frame ran boxed
(defn numberOfTrailingZeros
  "Long.numberOfTrailingZeros(long): the zero bits below the lowest one bit of the 64-bit two's complement — 64 for 0"
  [x]
  (let [[hi lo] (n/split64 (n/number-arg! x))
        u (if (= lo 0) (-unsigned32 hi) lo)]
    (loop [k (if (= lo 0) 32 0) u u]
      (cond (= u 0) 64
            (= (- u (* 2 (quot u 2))) 1) k
            :else (recur (+ k 1) (quot u 2))))))

(defn bitCount
  "Long.bitCount(long): the one bits of the 64-bit two's complement — 64 for -1"
  [x]
  (let [[hi lo] (n/split64 (n/number-arg! x))]
    (loop [k 0 u (-unsigned32 hi) v lo]
      (cond (not (= u 0)) (recur (+ k (- u (* 2 (quot u 2)))) (quot u 2) v)
            (not (= v 0)) (recur (+ k (- v (* 2 (quot v 2)))) 0 (quot v 2))
            :else k))))

(defn reverse
  "Long.reverse(long): the bits of the 64-bit two's complement in reverse order: the result's high limb is the
   reversed low limb and its low limb the reversed high one (a shim's defn of a core name is a Java static only)"
  [x]
  (let [[hi lo] (n/split64 (n/number-arg! x))
        rhi (-reverse32 lo)
        rlo (-reverse32 (-unsigned32 hi))]
    (n/join64 (if (>= rhi 2147483648) (- rhi 4294967296) rhi) rlo)))

(defn sum "Long.sum: wraps, as the JDK's, under either --long-overflow mode" [a b] (unchecked-add a b))
(defn max [a b] (if (>= a b) a b))
(defn min [a b] (if (<= a b) a b))
(defn abs [a] (if (< a 0) (unchecked-negate a) a))

(i/register-class! "java.lang.Long"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn [x] (if (string? x) (parseLong x) (n/number-arg! x)))
   :methods {"longValue"   (fn [this] this)
             "intValue"    (fn [this] (n/wrap-bits this 32))
             "shortValue"  (fn [this] (n/wrap-bits this 16))
             "byteValue"   (fn [this] (n/wrap-bits this 8))
             "doubleValue" (fn [this] (n/->double this))
             "floatValue"  (fn [this] (n/->double this))
             "compareTo"   (fn [this o] (compare-longs this o))
             "equals"      (fn [this o] (and (= (i/class-name-of o) "java.lang.Long") (= this o)))
             "hashCode"    (fn [this] (hashCode this))
             "toString"    (fn [this] (toString this))
             ;; the JS Number formatters, through the double surface (a Long past 2^53 rounds to its nearest
             ;; double there, as the JS formatters read a number)
             "toFixed"       (fn [this & ds] (dbl/toFixed (n/->double this) (if (empty? ds) 0 (first ds))))
             "toExponential" (fn [this & ds] (if (empty? ds) (dbl/toExponential (n/->double this)) (dbl/toExponential (n/->double this) (first ds))))
             "toPrecision"   (fn [this & ds] (if (empty? ds) (dbl/toPrecision (n/->double this)) (dbl/toPrecision (n/->double this) (first ds))))}})
