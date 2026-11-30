(ns java.lang.Number
  "java.lang.Number — the abstract superclass of the boxed numbers (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). ValueScript's numbers are its own: an integer is a java.lang.Long, a
   float a java.lang.Double (vs.interop/class-name-of); Integer, Short, Byte and Float collapse into them.

   This file also holds what the boxed-number classes share, as the JDK's own package-private helpers do:
     · Character.digit's value of a digit (java.lang.Character's: every Nd block, the Latin letters);
     · the exact integer grammar of Long.parseLong / Integer.parseInt over any radix. The range test runs on
       an exact two-limb accumulator (hi * 2^32 + lo, both limbs well inside 2^53), so it is exact past 2^53
       where a ValueScript number is a double; the value is then hi * 2^32 + lo, one rounding — the nearest
       double, as the reader reads an integer literal past 2^53 (exact once longs are 64-bit: packet A2);
     · the radix renderer of a two-limb integer (Long.toString / toHexString / Integer.toBinaryString …);
     · the narrowing conversions ((int) (short) (byte) of a long, (long) (int) of a double).
   The JDK's NumberFormatException messages are part of the surface: rows assert them." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Character :as c]))

(def two32 4294967296)
(def two31 2147483648)

;; ── exceptions ───────────────────────────────────────────────────────────────────────────────────────
(defn nfe!
  "throws java.lang.NumberFormatException with message `msg`"
  [msg]
  (i/throw! "java.lang.NumberFormatException" msg))

(defn input-string
  "NumberFormatException.forInputString(s, radix)'s message"
  [s radix]
  (if (= radix 10)
    (str "For input string: \"" s "\"")
    (str "For input string: \"" s "\" under radix " radix)))

(defn class-cast!
  "throws java.lang.ClassCastException: x's class cannot be cast to class `to` (the JVM's wording)"
  [x to]
  (i/throw! "java.lang.ClassCastException"
            (str "class " (i/class-name-of x) " cannot be cast to class " to)))

(defn string-arg!
  "the string `s` a parse method takes: nil is NumberFormatException \"Cannot parse null string: null\" (the
   JDK's), a non-string a ClassCastException"
  [s]
  (cond (nil? s) (nfe! "Cannot parse null string: null")
        (string? s) s
        :else (class-cast! s "java.lang.String")))

(defn radix!
  "`radix` when it is within [Character.MIN_RADIX, Character.MAX_RADIX], else the JDK's NumberFormatException"
  [radix]
  (cond (< radix 2) (nfe! (str "radix " radix " less than Character.MIN_RADIX"))
        (> radix 36) (nfe! (str "radix " radix " greater than Character.MAX_RADIX"))
        :else radix))

;; ── digits ───────────────────────────────────────────────────────────────────────────────────────────
;; Character.digit's value of a digit is java.lang.Character's digit-value (every Nd block, and the Latin letters)
(defn digit-value [cp radix] (c/digit-value cp radix))

(def digit-chars "0123456789abcdefghijklmnopqrstuvwxyz")

;; ── exact integers as two limbs: n = hi * 2^32 + lo, 0 <= lo < 2^32 ─────────────────────────────────
(defn floor-num
  "the floor of the number q, exactly"
  [q]
  (let [t (quot q 1)]
    (if (and (< q 0) (not= t q)) (- t 1) t)))

(defn split64
  "the integer n as limbs [hi lo]: n = hi * 2^32 + lo with lo in [0, 2^32) — exact for every integral double
   (the division by 2^32 is exact, and n - hi * 2^32 is a difference within a factor of two), and for a long past
   i32 its exact bits (UP1 A2: a long past 2^53 is exact, its double is not — MEASURED before, on chain s3:
   (Double/longBitsToDouble 4833211453663358545) answered 1.338163280546816E15, the JDK 1.3381632805467082E15)"
  [n]
  (if (= 2 (vs.core/rt-litkind n))
    (let [lo (vs.core/rt-litbits-lo n)]
      [(vs.core/rt-litbits-hi n) (if (< lo 0) (+ lo two32) lo)])
    (let [hi (floor-num (/ n two32))]
      [hi (- n (* hi two32))])))

;; THE FAST FORM (perf-C 2026-11-30): the limb arithmetic below runs through two32, so what it answers is the
;; double form of an integer even when the value fits 32 bits — equal to the kernel's INT32 form by `=`, printed the
;; same, but not `rt-int32?`, and every compare or add against it leaves the compiled fast path. MEASURED before
;; (integration 3bfc095ecd, pair f7a16406d0478f27, wasmtime 45.0.1, bench/perfc/loop_floor_rows.vs, n = 100,000): a
;; counted loop whose bound came from Long/parseLong or Integer/parseInt 186–194 ns and 0.34 allocations an iteration;
;; the same bound from parse-long, or through (long n), 1.0–1.4 ns and 0. 58 of bench/jolt's programs parse their size
;; with Integer/parseInt. So an integer that fits 32 bits leaves here in the INT32 form: (long v) is exact for it.
(defn canon-int
  "v itself, in the kernel's 32-bit integer form when it fits one (the form parse-long and (long x) answer)"
  [v]
  ;; clojure.core's long by its core row, not this namespace's `long`: {:vs/lang true} reads (long v) as the VS-language
  ;; truncation, whose answer stays in the double form (MEASURED: with (long v) here, re-minted, rt-int32? still false
  ;; and the loop still 201-208 ns)
  (if (and (<= -2147483648 v) (<= v 2147483647)) (vs.core/prog--long--1 v) v))

(defn join64
  "the integer hi * 2^32 + lo: a double while it is exact (below 2^53 in magnitude), past that the long of those
   bits exactly (UP1 A2: the double nearest it was no long — Double/doubleToLongBits of 0.1 lost its low bits)"
  [hi lo]
  (let [v (+ (* hi two32) lo)]
    (if (and (< -9007199254740992 v) (< v 9007199254740992)) (canon-int v) (vs.core/rt-lng-bits hi lo))))

(defn neg-limbs
  "the limbs of -(hi * 2^32 + lo)"
  [hi lo]
  (if (= lo 0) [(- 0 hi) 0] [(- (- 0 hi) 1) (- two32 lo)]))

(defn limbs->string
  "the digits in `radix` (2-36, lowercase) of the non-negative integer hi * 2^32 + lo (hi < 2^32): the
   long division runs on limbs, each step exact (a remainder times 2^32 plus lo stays below 2^38)"
  [hi lo radix]
  (loop [hi hi lo lo acc '()]
    (let [qh (quot hi radix)
          t  (+ (* (- hi (* qh radix)) two32) lo)
          ql (quot t radix)
          d  (- t (* ql radix))
          acc (cons (subs digit-chars d (+ d 1)) acc)]
      (if (and (= qh 0) (= ql 0))
        (apply str acc)
        (recur qh ql acc)))))

(defn integral->string
  "Long.toString(n, radix): n's digits in `radix` with a leading - when negative; a radix outside [2, 36]
   is 10, as the JDK's"
  [n radix]
  (let [radix (if (or (< radix 2) (> radix 36)) 10 radix)
        [hi lo] (split64 n)]
    (if (< hi 0)
      (let [[mh ml] (neg-limbs hi lo)] (str "-" (limbs->string mh ml radix)))
      (limbs->string hi lo radix))))

(defn unsigned->string
  "the digits in `radix` of the low `bits` (32 or 64) bits of n read as unsigned — Long.toHexString,
   Integer.toBinaryString and their kin"
  [n bits radix]
  (let [[hi lo] (split64 n)]
    (if (= bits 32)
      (limbs->string 0 lo radix)
      (limbs->string (if (< hi 0) (+ hi two32) hi) lo radix))))

;; ── the integer grammar ──────────────────────────────────────────────────────────────────────────────
(defn parse-integral
  "the JDK's Long.parseLong / Integer.parseInt grammar: an optional sign, then one digit of `radix` at least
   and nothing else (no whitespace, no prefix); the value must lie within [-(neg-hi*2^32 + neg-lo),
   pos-hi*2^32 + pos-lo]. The value, or nil when `s` spells none in range (the caller raises)."
  [s radix pos-hi pos-lo neg-hi neg-lo]
  (let [cps (mapv int s)
        n   (count cps)
        c0  (if (> n 0) (nth cps 0) 0)
        neg (= c0 45)
        k0  (if (or neg (= c0 43)) 1 0)
        lh  (if neg neg-hi pos-hi)
        ll  (if neg neg-lo pos-lo)]
    (if (>= k0 n)
      nil
      (loop [k k0 hi 0 lo 0]
        (if (= k n)
          (cond (and (= hi 0) (= lo 0)) 0
                neg (canon-int (- (* (- 0 hi) two32) lo))
                :else (join64 hi lo))
          (let [d (digit-value (nth cps k) radix)]
            (if (< d 0)
              nil
              (let [t   (+ (* lo radix) d)
                    tq  (quot t two32)
                    lo2 (- t (* tq two32))
                    hi2 (+ (* hi radix) tq)]
                (if (or (> hi2 lh) (and (= hi2 lh) (> lo2 ll)))
                  nil
                  (recur (+ k 1) hi2 lo2))))))))))

(defn parse-integral!
  "parse-integral, raising the JDK's NumberFormatException where it answers nil"
  [s radix pos-hi pos-lo neg-hi neg-lo]
  (let [s (string-arg! s)
        radix (radix! radix)
        v (parse-integral s radix pos-hi pos-lo neg-hi neg-lo)]
    (if (nil? v) (nfe! (input-string s radix)) v)))

(defn decode-integral!
  "Long.decode / Integer.decode: an optional sign, then 0x 0X or # (hex), a leading 0 with more after it
   (octal), else decimal; a sign after the prefix is an error. The digits parse in that radix; on failure
   they parse once more with the sign in front (that is how the JDK reaches MIN_VALUE), whose error is the
   one raised."
  [nm pos-hi pos-lo neg-hi neg-lo]
  (let [nm (cond (nil? nm) (i/throw! "java.lang.NullPointerException"
                                     "Cannot invoke \"String.isEmpty()\" because \"nm\" is null")
                 (string? nm) nm
                 :else (class-cast! nm "java.lang.String"))
        n  (count nm)]
    (if (= n 0)
      (nfe! "Zero length string")
      (let [c0   (subs nm 0 1)
            neg  (= c0 "-")
            k    (if (or neg (= c0 "+")) 1 0)
            rest (subs nm k)
            [radix k] (cond (or (clojure.string/starts-with? rest "0x") (clojure.string/starts-with? rest "0X")) [16 (+ k 2)]
                            (clojure.string/starts-with? rest "#") [16 (+ k 1)]
                            (and (clojure.string/starts-with? rest "0") (> n (+ k 1))) [8 (+ k 1)]
                            :else [10 k])
            digits (subs nm k)]
        (if (or (clojure.string/starts-with? digits "-") (clojure.string/starts-with? digits "+"))
          (nfe! "Sign character in wrong position")
          (let [v (parse-integral digits radix pos-hi pos-lo neg-hi neg-lo)]
            (if (nil? v)
              (parse-integral! (if neg (str "-" digits) digits) radix pos-hi pos-lo neg-hi neg-lo)
              (if neg (- 0 v) v))))))))

;; ── conversions ──────────────────────────────────────────────────────────────────────────────────────
(defn ->double
  "x as a double box (java.lang.Double): (float? (->double 3)) is true — a DOUBLE box (UP1 A2, program-runtime.wat
   $mk_dbl), a Double whatever its value"
  [x]
  (vs.core/rt-dbl x))

(defn wrap-bits
  "the integer n narrowed to its low `bits` bits, sign-extended — Java's (int) / (short) / (byte) of a long"
  [n bits]
  (let [m (cond (= bits 32) two32 (= bits 16) 65536 :else 256)
        h (/ m 2)
        [_ lo] (split64 n)
        r (- lo (* (floor-num (/ lo m)) m))]
    (if (>= r h) (- r m) r)))

(defn nan?*
  "is x NaN"
  [x]
  (and (number? x) (NaN? x)))

(defn d2i
  "Java's (long) / (int) of a double: NaN is 0, the value truncated toward zero, saturating at [lo, hi]"
  [d lo hi]
  (cond (nan?* d) 0
        (<= d lo) lo
        (>= d hi) hi
        :else (quot d 1)))

(defn number-arg!
  "x when it is a number, else the JVM's ClassCastException"
  [x]
  (if (number? x) x (class-cast! x "java.lang.Number")))

(i/register-class! "java.lang.Number"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable"]
   :methods {"byteValue"   (fn [this] (wrap-bits (i/invoke this "intValue") 8))
             "shortValue"  (fn [this] (wrap-bits (i/invoke this "intValue") 16))}})
