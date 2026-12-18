(ns java.lang.Float
  "java.lang.Float — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A float collapses into java.lang.Double (the corpus's portable model:
   (class (float 1.5)) is java.lang.Double and (instance? Float 1.5) is true), so a float VALUE is a double
   holding a binary32 value: round-float rounds to the nearest one, ties to even, exactly.

   A double argument where the JDK takes a float passes Clojure's RT.floatCast first, as the compiler emits it:
   IllegalArgumentException \"Value out of range for float: <x>\" past ±Float.MAX_VALUE." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]
            [java.lang.Double :as d]))

(def MAX_VALUE 3.4028234663852886E38)
(def MIN_VALUE 1.401298464324817E-45)
(def MIN_NORMAL 1.1754943508222875E-38)
(def POSITIVE_INFINITY ##Inf)
(def NEGATIVE_INFINITY ##-Inf)
;; Float/NaN: see java/lang/Double.vs — a bare `NaN` reads as the number, so the var is defined by its qualified name (a macro before;
;; a library's own macro is not loaded within the prelude's load since U2.5)
(def java.lang.Float/NaN ##NaN)
(def MAX_EXPONENT 127)
(def MIN_EXPONENT -126)
(def SIZE 32)
(def BYTES 4)
;; Long/TYPE and its kin: the primitive class (Clojure's `(make-array Long/TYPE 2 3)` reads the name to pick the array's kind; L09 C11)
(def TYPE (i/class-for "float"))

(defn round-half-even
  "the integer nearest m >= 0 (m < 2^52), a tie to the even one"
  [m]
  (let [fl (n/floor-num m)
        df (- m fl)]
    (cond (> df 0.5) (+ fl 1)
          (< df 0.5) fl
          (== (rem fl 2) 0) fl
          :else (+ fl 1))))

(def two128 (d/scale2 1.0 128))

(defn round-float
  "the binary32 value nearest the number x (ties to even), as a double; past the largest float it is
   ±Infinity"
  [x]
  (let [x (n/number-arg! x)]
    (cond (NaN? x) x
          (or (= x ##Inf) (= x ##-Inf) (== x 0)) x
          :else (let [neg (< x 0)
                      a   (if neg (- 0 x) x)
                      e   (d/binary-exponent a)
                      q   (if (>= e -126) (- 23 e) 149)
                      v   (d/scale2 (round-half-even (d/scale2 a q)) (- 0 q))
                      v   (if (>= v two128) ##Inf v)]
                  (n/->double (if neg (- 0 v) v))))))

(defn float-cast!
  "Clojure's RT.floatCast of a double: x itself, or IllegalArgumentException past ±Float.MAX_VALUE"
  [x]
  (let [x (n/number-arg! x)]
    (if (or (< x (- 0 MAX_VALUE)) (> x MAX_VALUE))
      (i/throw! "java.lang.IllegalArgumentException" (str "Value out of range for float: " (d/toString x)))
      x)))

(defn parseFloat
  "Float.parseFloat(s): Double.parseDouble's grammar, the value rounded to a float"
  [s]
  (round-float (d/parseDouble s)))

(defn valueOf
  "Float.valueOf(String) / (float)"
  [x]
  (if (number? x) (round-float (float-cast! x)) (parseFloat x)))

(defn isNaN [f] (NaN? f))
(defn isInfinite [f] (or (= f ##Inf) (= f ##-Inf)))
(defn isFinite [f] (not (or (NaN? f) (= f ##Inf) (= f ##-Inf))))

(defn float-bits
  "the IEEE-754 binary32 bits, as a signed int, of the float value f (NaN canonical 0x7fc00000)"
  [f]
  (if (NaN? f)
    2143289344
    (let [neg (or (< f 0) (d/neg-zero? f))
          a   (if (< f 0) (- 0 f) f)
          [be mant] (cond (== a 0) [0 0]
                          (= a ##Inf) [255 0]
                          :else (let [e (d/binary-exponent a)]
                                  (if (>= e -126)
                                    [(+ e 127) (long (* (- (d/scale2 a (- 0 e)) 1) 8388608))]
                                    [0 (long (d/scale2 a 149))])))
          v   (+ (* be 8388608) mant)]
      (if neg (- v n/two31) v))))

(defn floatToIntBits
  "Float.floatToIntBits of x (RT.floatCast'd, rounded to a float)"
  [x]
  (float-bits (round-float (float-cast! x))))

(defn floatToRawIntBits
  "Float.floatToRawIntBits: as floatToIntBits (a ValueScript NaN carries no payload)"
  [x]
  (floatToIntBits x))

(defn intBitsToFloat
  "Float.intBitsToFloat: the float whose binary32 bits are the int n (RT.intCast'd), as a double"
  [n]
  (let [n (n/number-arg! n)]
    (if (or (< n -2147483648) (> n 2147483647))
      (i/throw! "java.lang.IllegalArgumentException" (str "Value out of range for int: " n))
      (let [u    (if (< n 0) (+ n n/two32) n)
            neg  (>= u n/two31)
            v    (if neg (- u n/two31) u)
            be   (quot v 8388608)
            mant (- v (* be 8388608))
            mag  (cond (= be 255) (if (= mant 0) ##Inf ##NaN)
                       (= be 0) (d/scale2 mant -149)
                       :else (d/scale2 (+ 8388608 mant) (- be 150)))]
        (cond (NaN? mag) mag
              (and neg (== mag 0)) -0.0
              neg (n/->double (- 0 mag))
              :else (n/->double mag))))))

(defn round-digits
  "the decimal digits `digs` (value d1.d2… * 10^e) rounded half-up to p digits: [digits e]"
  [digs e p]
  (if (<= (count digs) p)
    [digs e]
    (let [head (subs digs 0 p)]
      (if (< (.charCodeAt digs p) 53)
        [head e]
        (let [t (str (+ (parse-long head) 1))]
          (if (> (count t) p) [(subs t 0 p) (+ e 1)] [t e]))))))

(defn toString
  "Float.toString(f): the shortest decimal that rounds back to the float (two digits at least, the closest),
   laid out as Double.toString lays it out"
  [x]
  (let [f (round-float x)]
    (cond (NaN? f) "NaN"
          (= f ##Inf) "Infinity"
          (= f ##-Inf) "-Infinity"
          (== f 0) (if (d/neg-zero? f) "-0.0" "0.0")
          :else (let [neg (< f 0)
                      a   (if neg (- 0 f) f)
                      [digs e] (d/shortest-digits a)]
                  (loop [p 1]
                    (let [[cd ce] (round-digits digs e p)
                          v (parse-double (str "0." cd "e" (+ ce 1)))]
                      (if (or (= (round-float v) a) (>= p 9))
                        (let [[cd ce] (if (= p 1) (round-digits digs e 2) [cd ce])
                              cd (loop [t cd]
                                   (if (and (> (count t) 1) (clojure.string/ends-with? t "0"))
                                     (recur (subs t 0 (- (count t) 1)))
                                     t))]
                          (d/layout neg cd ce))
                        (recur (+ p 1)))))))))

(defn compare [a b] (d/compare-doubles a b))
(defn hashCode [x] (floatToIntBits x))
(defn sum [a b] (round-float (+ (double a) (double b))))
(defn max [a b] (d/max a b))
(defn min [a b] (d/min a b))

(i/register-class! "java.lang.Float"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn [x] (if (string? x) (parseFloat x) (round-float (float-cast! x))))})

;; the collapse: a float is a java.lang.Double, so a Double is an instance of Float — (instance? Float 1.5)
(i/register-class! "java.lang.Double"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable" "java.lang.Float"]})
