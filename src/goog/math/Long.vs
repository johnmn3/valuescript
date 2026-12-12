(ns goog.math.Long
  "goog.math.Long — Closure's 64-bit two's-complement integer, as test.check's splittable random number generator uses
   it (CLJSJ; docs/cljs-compat/design.md §2.2). A Long is an immutable instance {:vs-type \"goog.math.Long\" :low_ l
   :high_ h} of two signed 32-bit halves, so (.-low_ x) / (.-high_ x) read them and (.add x y) dispatches through
   vs.cljs. Arithmetic is modulo 2^64 over four 16-bit limbs (Closure's own method); JavaScript's 32-bit bit operations
   are spelled here over longs (int32, uint32, shl32 …: a word sign-extended or in [0, 2^32)). The statics
   (fromBits, fromNumber, fromString, getOne …) are this namespace's fns, as `(:require [goog.math.Long :as long])`
   then `long/fromBits` reaches them; the global goog.math.Long is the class, for instance?."
  (:require [vs.cljs :as j]))

;; ── 32-bit words, as JavaScript's bit operations see a number ──────────────────────────────────────────────────────
;; A word is held in a long: int32 sign-extended, uint32 in [0, 2^32). A long argument is its own word source; a
;; double (a JavaScript number from outside) is floored and taken mod 2^32 first, NaN and the infinities as 0.
(def two16 65536)
(def two31 2147483648)
(def two32 4294967296)
(defn- word64 [x]
  (if (integer? x)
    x
    (let [f (j/js-floor x)] (if (or (j/nan? f) (= f j/infinity) (= f (- 0 j/infinity))) 0 (long (rem f 4294967296.0))))))
(defn uint32 [x] (bit-and (word64 x) 4294967295))
(defn int32 [x] (unchecked-int (word64 x)))
(defn shl32 [x n] (int32 (bit-shift-left (uint32 x) (mod (long n) 32))))
(defn ushr32 [x n] (bit-shift-right (uint32 x) (mod (long n) 32)))
(defn shr32 [x n] (bit-shift-right (int32 x) (mod (long n) 32)))

;; bit-and / bit-or / bit-xor of two sign-extended 32-bit words is a sign-extended 32-bit word
(defn and32 [x y] (bit-and (int32 x) (int32 y)))
(defn or32 [x y] (bit-or (int32 x) (int32 y)))
(defn xor32 [x y] (bit-xor (int32 x) (int32 y)))
(defn not32 [x] (- -1 (int32 x)))

;; ── the representation ──────────────────────────────────────────────────────────────────────────────────────────
(defn fromBits [low high] {:vs-type "goog.math.Long" :low_ (int32 low) :high_ (int32 high)})
(defn long? [x] (and (map? x) (= (get x :vs-type) "goog.math.Long")))
(defn- lo [x] (get x :low_))
(defn- hi [x] (get x :high_))
(def ZERO (fromBits 0 0))
(def ONE (fromBits 1 0))
(def NEG_ONE (fromBits -1 -1))
(def MAX_VALUE (fromBits -1 2147483647))
(def MIN_VALUE (fromBits 0 -2147483648))
(defn getZero [] ZERO)
(defn getOne [] ONE)
(defn getNegOne [] NEG_ONE)
(defn getMaxValue [] MAX_VALUE)
(defn getMinValue [] MIN_VALUE)

;; the four unsigned 16-bit limbs of x, low first, and back
(defn- limbs [x]
  (let [l (uint32 (lo x)) h (uint32 (hi x))]
    [(mod l two16) (quot l two16) (mod h two16) (quot h two16)]))
(defn- from-limbs [c0 c1 c2 c3]
  (fromBits (+ (* (mod c1 two16) two16) (mod c0 two16)) (+ (* (mod c3 two16) two16) (mod c2 two16))))

(defn add [x y]
  (let [a (limbs x) b (limbs y)
        c0 (+ (nth a 0) (nth b 0))
        c1 (+ (nth a 1) (nth b 1) (quot c0 two16))
        c2 (+ (nth a 2) (nth b 2) (quot c1 two16))
        c3 (+ (nth a 3) (nth b 3) (quot c2 two16))]
    (from-limbs c0 c1 c2 c3)))

(defn bit-not* [x] (fromBits (not32 (lo x)) (not32 (hi x))))
(defn negate [x] (add (bit-not* x) ONE))
(defn subtract [x y] (add x (negate y)))

(defn multiply
  "x * y modulo 2^64: the limb products with their carries (two's complement needs no sign case modulo 2^64)"
  [x y]
  (let [a (limbs x) b (limbs y)
        a0 (nth a 0) a1 (nth a 1) a2 (nth a 2) a3 (nth a 3)
        b0 (nth b 0) b1 (nth b 1) b2 (nth b 2) b3 (nth b 3)
        c0 (* a0 b0)
        c1 (+ (quot c0 two16) (* a1 b0) (* a0 b1))
        c2 (+ (quot c1 two16) (* a2 b0) (* a1 b1) (* a0 b2))
        c3 (+ (quot c2 two16) (* a3 b0) (* a2 b1) (* a1 b2) (* a0 b3))]
    (from-limbs c0 c1 c2 c3)))

(defn and* [x y] (fromBits (and32 (lo x) (lo y)) (and32 (hi x) (hi y))))
(defn or* [x y] (fromBits (or32 (lo x) (lo y)) (or32 (hi x) (hi y))))
(defn xor* [x y] (fromBits (xor32 (lo x) (lo y)) (xor32 (hi x) (hi y))))

(defn shiftLeft [x n]
  (let [n (mod (long n) 64)]
    (cond (= n 0) x
          (< n 32) (fromBits (shl32 (lo x) n) (or32 (shl32 (hi x) n) (ushr32 (lo x) (- 32 n))))
          :else (fromBits 0 (shl32 (lo x) (- n 32))))))
(defn shiftRight [x n]
  (let [n (mod (long n) 64)]
    (cond (= n 0) x
          (< n 32) (fromBits (or32 (ushr32 (lo x) n) (shl32 (hi x) (- 32 n))) (shr32 (hi x) n))
          :else (fromBits (shr32 (hi x) (- n 32)) (if (>= (hi x) 0) 0 -1)))))
(defn shiftRightUnsigned [x n]
  (let [n (mod (long n) 64)]
    (cond (= n 0) x
          (< n 32) (fromBits (or32 (ushr32 (lo x) n) (shl32 (hi x) (- 32 n))) (ushr32 (hi x) n))
          (= n 32) (fromBits (hi x) 0)
          :else (fromBits (ushr32 (hi x) (- n 32)) 0))))

(defn isZero [x] (and (= (lo x) 0) (= (hi x) 0)))
(defn isNegative [x] (< (hi x) 0))
(defn isOdd [x] (= (mod (lo x) 2) 1))
(defn equals [x y] (and (long? y) (= (lo x) (lo y)) (= (hi x) (hi y))))
(defn compare* [x y]
  (cond (equals x y) 0
        (< (hi x) (hi y)) -1
        (> (hi x) (hi y)) 1
        (< (uint32 (lo x)) (uint32 (lo y))) -1
        :else 1))
(defn getHighBits [x] (hi x))
(defn getLowBits [x] (lo x))
(defn getLowBitsUnsigned [x] (uint32 (lo x)))
(defn toNumber
  "x as a JavaScript number: a double, rounded as JavaScript's high * 2^32 + low is"
  [x]
  (+ (* (double (hi x)) 4294967296.0) (double (uint32 (lo x)))))
(defn toInt [x] (lo x))

(defn fromInt [v] (let [v (int32 v)] (fromBits v (if (< v 0) -1 0))))
(defn fromNumber
  "the Long of number v: a long's own 64 bits; a double as Closure reads it (NaN 0, clamped at ±2^63, else its
   integer part's two words)"
  [v]
  (cond (integer? v) (fromBits (bit-and v 4294967295) (bit-shift-right v 32))
        (j/nan? v) ZERO
        (<= v -9.223372036854775808E18) MIN_VALUE
        (>= (+ v 1.0) 9.223372036854775808E18) MAX_VALUE
        (< v 0) (negate (fromNumber (- 0.0 v)))
        :else (fromBits (mod v 4294967296.0) (j/js-floor (/ v 4294967296.0)))))

(def -digits "0123456789abcdefghijklmnopqrstuvwxyz")
(defn toString*
  "x's digits in `radix` (2-36; default 10), a minus sign first when negative"
  [x radix]
  (let [radix (if (nil? radix) 10 (long radix))]
    (cond
      (isZero x) "0"
      (isNegative x) (if (equals x MIN_VALUE)
                       ;; -2^63 has no positive twin: its magnitude's digits, read unsigned
                       (str "-" (toString* (shiftRightUnsigned x 0) radix))
                       (str "-" (toString* (negate x) radix)))
      :else
      (loop [ls (limbs x) out ()]
        (if (every? (fn [d] (= d 0)) ls)
          (apply str out)
          ;; long division of the four limbs (high first) by radix
          (let [q3 (quot (nth ls 3) radix) r3 (mod (nth ls 3) radix)
                t2 (+ (* r3 two16) (nth ls 2)) q2 (quot t2 radix) r2 (mod t2 radix)
                t1 (+ (* r2 two16) (nth ls 1)) q1 (quot t1 radix) r1 (mod t1 radix)
                t0 (+ (* r1 two16) (nth ls 0)) q0 (quot t0 radix) r0 (mod t0 radix)]
            (recur [q0 q1 q2 q3] (cons (subs -digits r0 (inc r0)) out))))))))

(defn fromString
  "the Long the digits s (an optional minus sign first) spell in `radix` (default 10): Closure's eight digits a step"
  [s radix]
  (let [radix (if (nil? radix) 10 (long radix))
        s (j/to-str s)]
    (cond
      (= s "") (j/throw-type-error! "number format error: empty string")
      (= (subs s 0 1) "-") (negate (fromString (subs s 1) radix))
      :else
      (let [n (count s)
            step (fromNumber (reduce * 1 (repeat 8 radix)))]
        (loop [i 0 result ZERO]
          (if (< i n)
            (let [size (min 8 (- n i))
                  v (j/parse-int (subs s i (+ i size)) radix)
                  mult (if (< size 8) (fromNumber (reduce * 1 (repeat size radix))) step)]
              (recur (+ i 8) (add (multiply result mult) (fromNumber v))))
            result))))))

(j/register-class! "goog.math.Long"
  {:super "js.Object"
   :methods {"add" add "subtract" subtract "multiply" multiply "negate" negate "not" bit-not*
             "and" and* "or" or* "xor" xor*
             "shiftLeft" shiftLeft "shiftRight" shiftRight "shiftRightUnsigned" shiftRightUnsigned
             "isZero" isZero "isNegative" isNegative "isOdd" isOdd "equals" equals
             "notEquals" (fn [x y] (not (equals x y))) "compare" compare*
             "lessThan" (fn [x y] (< (compare* x y) 0)) "lessThanOrEqual" (fn [x y] (<= (compare* x y) 0))
             "greaterThan" (fn [x y] (> (compare* x y) 0)) "greaterThanOrEqual" (fn [x y] (>= (compare* x y) 0))
             "getHighBits" getHighBits "getLowBits" getLowBits "getLowBitsUnsigned" getLowBitsUnsigned
             "toNumber" toNumber "toInt" toInt
             "toString" (fn [x & r] (toString* x (first r)))
             "valueOf" toNumber}})

(def ctor
  (j/register-global! "goog.math.Long"
    (j/make-ctor "goog.math.Long"
                 (fn [low high] (fromBits low high))
                 nil
                 [["fromBits" fromBits] ["fromInt" fromInt] ["fromNumber" fromNumber]
                  ["fromString" (fn [s & r] (fromString s (first r)))]
                  ["getZero" getZero] ["getOne" getOne] ["getNegOne" getNegOne]
                  ["getMaxValue" getMaxValue] ["getMinValue" getMinValue]])))
