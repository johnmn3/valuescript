(ns java.lang.StrictMath
  "java.lang.StrictMath — the JDK surface (UP1 A6a; the clinj model, contract test/up1-conformance/A6-CONTRACT.md).

   The JDK specifies StrictMath's transcendental methods as fdlibm's algorithms, bit for bit: this file ports fdlibm
   5.3 as JDK 21 carries it (java.lang.FdLibm) — sin cos tan asin acos atan atan2 exp log log10 log1p expm1 sinh cosh
   tanh cbrt hypot pow — and computes the exactly specified methods (sqrt correctly rounded, floor ceil rint round,
   IEEEremainder, ulp nextUp nextDown nextAfter getExponent scalb copySign signum abs max min) to their one answer.
   Every result was checked against the JDK's own StrictMath on this box (A6a-REPORT.md: the reference run).

   fdlibm reads a double's IEEE-754 words (__HI / __LO). ValueScript has no bit reinterpretation of a double, so
   -words computes them from the value, exactly: the binary exponent by exact power-of-two scaling, the fraction
   read off. All other arithmetic is the IEEE double arithmetic the JDK runs, in fdlibm's order of operations.

   Representation (the numeric tower is packet A2's): ValueScript arithmetic answers an integer box for an integral
   result that fits an int, and 0 for -0.0. So a method the JDK types double re-boxes its answer as a double (-dbl)
   and gives each signed zero explicitly; an integer argument is a long, a float one a double (Clojure's reflector
   picks the overload by the argument's class: a non-number is IllegalArgumentException for an overloaded method,
   ClassCastException — NullPointerException for nil — for a method with one double parameter, as on the JVM).

   fdlibm: Copyright (C) 1993, 2004 by Sun Microsystems, Inc. All rights reserved. Developed at SunSoft, a Sun
   Microsystems, Inc. business. Permission to use, copy, modify, and distribute this software is freely granted,
   provided that this notice is preserved." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.Random]))

(def E 2.718281828459045)
(def PI 3.141592653589793)
(def TAU 6.283185307179586)

;; ── arguments and results ─────────────────────────────────────────────────────────────────────────────────────────
(defn -cce!
  "the JVM's ClassCastException for x where a java.lang.Number was required"
  [x]
  (let [c (i/class-name-of x)]
    (i/throw! "java.lang.ClassCastException"
              (str "class " c " cannot be cast to class java.lang.Number ("
                   (if (clojure.string/starts-with? c "java.")
                     (str c " and java.lang.Number are in module java.base of loader 'bootstrap')")
                     (str c " is in unnamed module of loader 'app'; java.lang.Number is in module java.base of loader 'bootstrap')"))))))

(defn -d
  "the value a method with one double parameter takes (Clojure's RT.doubleCast of the argument)"
  [x]
  (cond (number? x) x
        (nil? x) (i/throw! "java.lang.NullPointerException"
                           "Cannot invoke \"java.lang.Number.doubleValue()\" because \"x\" is null")
        :else (-cce! x)))

(defn -nomatch!
  "Clojure's reflector finding no overload of `m` for the arguments' classes"
  [m n]
  (i/throw! "java.lang.IllegalArgumentException" (str "No matching method " m " found taking " n " args")))

(defn -dbl
  "r as the double the JDK answers — a java.lang.Double whatever its value (UP1 A2: a DOUBLE box,
   program-runtime.wat $mk_dbl), so (Math/floor 2.5) is 2.0, not the integer box an integral arithmetic result is"
  [r]
  (vs.core/rt-dbl r))

(def -nz -0.0)

(defn -negz?
  "is x the double -0.0"
  [x]
  (and (= x 0) (= (/ 1 x) ##-Inf)))

(defn -neg
  "-x, its signed zero kept (ValueScript's (- 0) is 0)"
  [x]
  (if (= x 0) (if (-negz? x) 0.0 -nz) (- x)))

(defn -fabs
  "|x| for internal use: 0 for either zero"
  [x]
  (if (<= x 0) (- 0 x) x))

(defn -signed
  "r with the sign `neg` asks for when r is a zero (an arithmetic zero is +0)"
  [r neg]
  (if (and neg (= r 0)) -nz r))

;; ── exact binary scaling, and the IEEE-754 words ──────────────────────────────────────────────────────────────────
(defn -bexp
  "[e m] with a = m * 2^e exactly, 1 <= m < 2, for a finite a > 0 (a subnormal included): each step a multiplication
   by a power of two, so exact"
  [a]
  (if (>= a 2.0)
    (let [s (>= a 1.3407807929942597E154) a (if s (* a 7.458340731200207E-155) a) e (if s 512 0)
          s (>= a 1.157920892373162E77) a (if s (* a 8.636168555094445E-78) a) e (if s (+ e 256) e)
          s (>= a 3.402823669209385E38) a (if s (* a 2.938735877055719E-39) a) e (if s (+ e 128) e)
          s (>= a 1.8446744073709552E19) a (if s (* a 5.421010862427522E-20) a) e (if s (+ e 64) e)
          s (>= a 4294967296.0) a (if s (* a 2.3283064365386963E-10) a) e (if s (+ e 32) e)
          s (>= a 65536.0) a (if s (* a 1.52587890625E-5) a) e (if s (+ e 16) e)
          s (>= a 256.0) a (if s (* a 0.00390625) a) e (if s (+ e 8) e)
          s (>= a 16.0) a (if s (* a 0.0625) a) e (if s (+ e 4) e)
          s (>= a 4.0) a (if s (* a 0.25) a) e (if s (+ e 2) e)
          s (>= a 2.0) a (if s (* a 0.5) a) e (if s (+ e 1) e)]
      [e a])
    (if (>= a 1.0)
      [0 a]
      (let [s (< a 2.2250738585072014E-308) a (if s (* a 1.8014398509481984E16) a) e (if s -54 0)
            s (< a 1.4916681462400413E-154) a (if s (* a 1.3407807929942597E154) a) e (if s (- e 512) e)
            s (< a 1.727233711018889E-77) a (if s (* a 1.157920892373162E77) a) e (if s (- e 256) e)
            s (< a 5.877471754111438E-39) a (if s (* a 3.402823669209385E38) a) e (if s (- e 128) e)
            s (< a 1.0842021724855044E-19) a (if s (* a 1.8446744073709552E19) a) e (if s (- e 64) e)
            s (< a 4.656612873077393E-10) a (if s (* a 4294967296.0) a) e (if s (- e 32) e)
            s (< a 3.0517578125E-5) a (if s (* a 65536.0) a) e (if s (- e 16) e)
            s (< a 0.0078125) a (if s (* a 256.0) a) e (if s (- e 8) e)
            s (< a 0.125) a (if s (* a 16.0) a) e (if s (- e 4) e)
            s (< a 0.5) a (if s (* a 4.0) a) e (if s (- e 2) e)
            s (< a 1.0) a (if s (* a 2.0) a) e (if s (- e 1) e)]
        [e a]))))

(defn -pow2
  "2^k exactly, for an integer k in [-1074, 1023]"
  [k]
  (if (< k -1022)
    (* (-pow2 (+ k 1000)) 9.332636185032189E-302)
    (let [n (if (< k 0) (- 0 k) k)
          r (if (= 0 (bit-and n 1)) 1.0 2.0)
          r (if (= 0 (bit-and n 2)) r (* r 4.0))
          r (if (= 0 (bit-and n 4)) r (* r 16.0))
          r (if (= 0 (bit-and n 8)) r (* r 256.0))
          r (if (= 0 (bit-and n 16)) r (* r 65536.0))
          r (if (= 0 (bit-and n 32)) r (* r 4294967296.0))
          r (if (= 0 (bit-and n 64)) r (* r 1.8446744073709552E19))
          r (if (= 0 (bit-and n 128)) r (* r 3.402823669209385E38))
          r (if (= 0 (bit-and n 256)) r (* r 1.157920892373162E77))
          r (if (= 0 (bit-and n 512)) r (* r 1.3407807929942597E154))]
      (if (< k 0) (/ 1.0 r) r))))

(defn -ldexp
  "x * 2^k for an integer k in [-1074, 1024], exact whenever the product is a normal double"
  [x k]
  (if (> k 1023) (* (* x 2.0) (-pow2 (- k 1))) (* x (-pow2 k))))

(defn -words
  "[hi lo]: fdlibm's __HI(x) — the high 32 bits of x's IEEE-754 pattern, a signed int — and __LO(x), the low 32 bits
   as an unsigned number; NaN reads as the canonical 0x7ff80000:0"
  [x]
  (cond
    (NaN? x) [2146959360 0]
    (= x 0) (if (-negz? x) [-2147483648 0] [0 0])
    :else
    (let [neg (< x 0)
          a (if neg (- 0 x) x)
          hl (cond
               (= a ##Inf) [2146435072 0]
               (< a 2.2250738585072014E-308)
                 (let [f (* (* a 4.49423283715579E307) 4503599627370496.0)   ; a * 2^1074: the fraction, an integer
                       h (quot f 4294967296.0)]
                   [h (- f (* h 4294967296.0))])
               :else
                 (let [em (-bexp a)
                       f (* (- (nth em 1) 1.0) 4503599627370496.0)            ; (m - 1) * 2^52, an integer < 2^52
                       h (quot f 4294967296.0)]
                   [(+ (* (+ (nth em 0) 1023) 1048576) h) (- f (* h 4294967296.0))]))]
      (if neg [(- (nth hl 0) 2147483648) (nth hl 1)] hl))))

(defn -hi [x] (nth (-words x) 0))
(defn -lo [x] (nth (-words x) 1))

(defn -from-words
  "the double whose IEEE-754 words are hi (a signed or an unsigned 32-bit int) and lo (unsigned)"
  [hi lo]
  (let [hu (if (< hi 0) (+ hi 4294967296.0) hi)
        neg (>= hu 2147483648.0)
        hb (if neg (- hu 2147483648.0) hu)
        be (quot hb 1048576)
        mant (+ (* (- hb (* be 1048576)) 4294967296.0) lo)
        mag (cond (= be 2047) (if (= mant 0) ##Inf ##NaN)
                  (= be 0) (* mant 4.9E-324)
                  :else (* (+ 1.0 (* mant 2.220446049250313E-16)) (-pow2 (- be 1023))))]
    (if neg (-neg mag) mag)))

(defn -zlo
  "x with its low word cleared (fdlibm's SET_LOW_WORD(x, 0)): x truncated toward zero to a multiple of
   2^(exponent - 20), exactly"
  [x]
  (cond
    (or (= x 0) (NaN? x) (= x ##Inf) (= x ##-Inf)) x
    :else
    (let [a (-fabs x)
          r (if (< a 2.2250738585072014E-308)
              (* (quot (* (* a 4.49423283715579E307) 1048576.0) 1) 2.121995791E-314)   ; a multiple of 2^-1042
              (let [em (-bexp a)]
                (* (/ (quot (* (nth em 1) 1048576.0) 1) 1048576.0) (-pow2 (nth em 0)))))]
      (if (< x 0) (- 0 r) r))))

;; ── the exactly specified methods ─────────────────────────────────────────────────────────────────────────────────
(defn -scalb
  "StrictMath.scalb(d, n): d * 2^n correctly rounded (the JDK's own loop: one rounding at most)"
  [d n]
  (cond
    (or (= d 0) (NaN? d) (= d ##Inf) (= d ##-Inf)) d
    :else
    (let [n (cond (< n -2099) -2099 (> n 2099) 2099 :else n)
          adj (rem n 512)
          neg (< d 0)
          a (* (if neg (- 0 d) d) (-pow2 adj))
          r (loop [a a k (- n adj)]
              (cond (> k 0) (recur (* a 1.3407807929942597E154) (- k 512))
                    (< k 0) (recur (* a 7.458340731200207E-155) (+ k 512))
                    :else a))]
      (if neg (-neg r) r))))

(defn -floor
  "StrictMath.floor: the largest integral double <= a (-0.0 kept, (-1, 0) to -1.0)"
  [a]
  (cond
    (or (NaN? a) (= a 0) (>= a 4503599627370496.0) (<= a -4503599627370496.0)) a
    (< a 0) (let [t (quot a 1)] (if (= t a) t (- t 1)))
    :else (quot a 1)))

(defn -ceil
  "StrictMath.ceil: the smallest integral double >= a; (-1, 0) answers -0.0"
  [a]
  (cond
    (or (NaN? a) (= a 0) (>= a 4503599627370496.0) (<= a -4503599627370496.0)) a
    (and (< a 0) (> a -1.0)) -nz
    (> a 0) (let [t (quot a 1)] (if (= t a) t (+ t 1)))
    :else (quot a 1)))

(defn -rint
  "StrictMath.rint: the integral double nearest a, ties to even (2^52 + |a| - 2^52, the JDK's own way)"
  [a]
  (cond
    (or (NaN? a) (= a 0)) a
    :else (let [neg (< a 0)
                m (if neg (- 0 a) a)
                m (if (< m 4503599627370496.0) (- (+ 4503599627370496.0 m) 4503599627370496.0) m)]
            (if neg (-neg m) m))))

(defn -round
  "StrictMath.round(double): floor(a + 1/2) computed exactly, as a long; NaN is 0, and past the long range the
   JDK's saturation, Long/MIN_VALUE and Long/MAX_VALUE exactly (UP1 A2 slice 6: vs.core/rt-lng-bits, as
   java.lang.Long's constants — a bare 9223372036854775807 here is the double 2^63; MEASURED on chain s6:
   (Math/round 1.0E300) answered 9223372036854776000)"
  [a]
  (cond
    (or (NaN? a) (= a 0)) 0
    (>= a 9.223372036854775807E18) (vs.core/rt-lng-bits 2147483647 -1)
    (<= a -9.223372036854775808E18) (vs.core/rt-lng-bits -2147483648 0)
    (or (>= a 4503599627370496.0) (<= a -4503599627370496.0)) (quot a 1)
    :else (let [t (-floor a)] (if (>= (- a t) 0.5) (+ t 1) t))))

(defn -getExponent
  "StrictMath.getExponent(double): the unbiased exponent; 1024 for NaN and the infinities, -1023 for zero and the
   subnormals"
  [d]
  (cond (or (NaN? d) (= d ##Inf) (= d ##-Inf)) 1024
        :else (let [a (-fabs d)]
                (if (< a 2.2250738585072014E-308) -1023 (nth (-bexp a) 0)))))

(defn -ulp
  "StrictMath.ulp(double): the distance to the next double of larger magnitude"
  [d]
  (cond (NaN? d) d
        (or (= d ##Inf) (= d ##-Inf)) ##Inf
        :else (let [a (-fabs d)]
                (if (< a 2.2250738585072014E-308) 4.9E-324 (-pow2 (- (nth (-bexp a) 0) 52))))))

(defn -next-down-pos
  "the largest double below the finite a > 0"
  [a]
  (if (< a 2.2250738585072014E-308)
    (- a 4.9E-324)
    (let [em (-bexp a)
          e (nth em 0)]
      (- a (-pow2 (if (and (= (nth em 1) 1.0) (> e -1022)) (- e 53) (- e 52)))))))

(defn -nextUp
  "StrictMath.nextUp(double)"
  [d]
  (cond (or (NaN? d) (= d ##Inf)) d
        (= d ##-Inf) -1.7976931348623157E308
        (= d 0) 4.9E-324
        (> d 0) (if (< d 2.2250738585072014E-308) (+ d 4.9E-324) (+ d (-pow2 (- (nth (-bexp d) 0) 52))))
        :else (-neg (-next-down-pos (- 0 d)))))

(defn -nextDown
  "StrictMath.nextDown(double)"
  [d]
  (cond (or (NaN? d) (= d ##-Inf)) d
        (= d 0) -4.9E-324
        :else (-neg (-nextUp (-neg d)))))

(defn -nextAfter
  "StrictMath.nextAfter(start, direction)"
  [start direction]
  (cond (or (NaN? start) (NaN? direction)) ##NaN
        (> start direction) (if (= start 0) -4.9E-324 (-nextDown start))
        (< start direction) (-nextUp start)
        :else direction))

(defn -copySign
  "StrictMath.copySign: |magnitude| with sign's sign (a NaN sign reads positive)"
  [magnitude sign]
  (let [m (if (NaN? magnitude) magnitude (-fabs magnitude))]
    (if (and (not (NaN? sign)) (or (< sign 0) (-negz? sign))) (-neg m) m)))

(defn -signum
  "StrictMath.signum(double): zero and NaN as themselves, else ±1.0"
  [d]
  (cond (or (= d 0) (NaN? d)) d
        (> d 0) 1.0
        :else -1.0))

(defn -dmax
  "StrictMath.max(double, double): NaN wins, -0.0 below 0.0"
  [a b]
  (cond (NaN? a) a
        (and (= a 0) (= b 0) (-negz? a)) b
        (>= a b) a
        :else b))

(defn -dmin
  "StrictMath.min(double, double): NaN wins, -0.0 below 0.0"
  [a b]
  (cond (NaN? a) a
        (and (= a 0) (= b 0) (-negz? b)) b
        (<= a b) a
        :else b))

(defn -split
  "Veltkamp's split: [hi lo] with hi + lo = a, each half 26 bits (a well inside the double range)"
  [a]
  (let [c (* 134217729.0 a) hi (- c (- c a))] [hi (- a hi)]))

(defn -sqrt
  "StrictMath.sqrt: IEEE-754's correctly rounded square root. Newton's iteration on the mantissa scaled into [1, 4),
   then the last bit decided exactly: r = m - y*y (Dekker's product, exact here) against y*ulp up and y*gap down —
   r is a multiple of ulp(y)^2, so the comparisons decide the rounding exactly"
  [x]
  (cond
    (NaN? x) x
    (= x 0) x
    (< x 0) ##NaN
    (= x ##Inf) x
    :else
    (let [em (-bexp x)
          e (nth em 0)
          h (if (= 0 (bit-and e 1)) (quot e 2) (quot (- e 1) 2))
          m (if (= e (* 2 h)) (nth em 1) (* 2.0 (nth em 1)))              ; x = m * 4^h, 1 <= m < 4
          y (loop [y (* 0.5 (+ 1.0 m)) k 0] (if (= k 6) y (recur (* 0.5 (+ y (/ m y))) (+ k 1))))
          y (loop [y y k 0]
              (let [u (if (>= y 2.0) 4.440892098500626E-16 2.220446049250313E-16)
                    d (if (or (= y 1.0) (= y 2.0)) (* 0.5 u) u)
                    p (* y y)
                    sp (-split y)
                    yh (nth sp 0) yl (nth sp 1)
                    err (+ (+ (- (* yh yh) p) (* 2.0 (* yh yl))) (* yl yl))
                    r (- (- m p) err)]
                (cond (>= k 3) y
                      (> r (* y u)) (recur (+ y u) (+ k 1))
                      (<= r (- 0 (* y d))) (recur (- y d) (+ k 1))
                      :else y)))]
      (* y (-pow2 h)))))

(defn -fmod
  "fmod(x, p), exact: |x| reduced by |p| shifted into place, one bit at a time on the 53-bit integer mantissas
   (fdlibm's __ieee754_fmod, its fixed-point loop on whole numbers); the sign is x's. x, p finite, p non-zero."
  [x p]
  (let [ax (-fabs x) ap (-fabs p)]
    (if (< ax ap)
      x
      (let [emx (-bexp ax)
            emp (-bexp ap)
            ep (nth emp 0)
            mx (* (nth emx 1) 4503599627370496.0)    ; the integer mantissas: |x| = mx * 2^(ex - 52)
            mp (* (nth emp 1) 4503599627370496.0)
            r (loop [n (- (nth emx 0) ep) mx mx]
                (let [z (- mx mp)
                      mx (if (< z 0) mx z)]
                  (if (= n 0) mx (recur (- n 1) (* 2.0 mx)))))
            v (* (* r 2.220446049250313E-16) (-pow2 ep))]
        (-signed (if (< x 0) (- 0 v) v) (< x 0))))))

(defn -IEEEremainder
  "StrictMath.IEEEremainder(x, p): x - n*p with n the integer nearest x/p (ties to even), exactly — fdlibm's
   e_remainder over an exact fmod"
  [x p]
  (cond
    (or (NaN? x) (NaN? p) (= x ##Inf) (= x ##-Inf) (= p 0)) ##NaN
    (or (= p ##Inf) (= p ##-Inf)) x
    :else
    (let [neg (or (< x 0) (-negz? x))
          ap (-fabs p)
          x (if (< ap 8.98846567431158E307) (-fmod x (+ ap ap)) x)          ; hp <= 0x7fdfffff: now |x| < 2p
          a (-fabs x)]
      (if (= a ap)
        (if neg -nz 0.0)
        (let [a (if (< ap 4.450147717014403E-308)
                  (if (> (+ a a) ap) (let [a (- a ap)] (if (>= (+ a a) ap) (- a ap) a)) a)
                  (let [h (* 0.5 ap)] (if (> a h) (let [a (- a ap)] (if (>= a h) (- a ap) a)) a)))]
          (if neg (-neg a) a))))))

;; ── fdlibm: trigonometric kernels on [-pi/4, pi/4] (k_sin.c, k_cos.c, k_tan.c) ───────────────────────────────────
(defn -ksin
  "__kernel_sin(x, y, iy): y is x's tail, iy 0 when y is 0"
  [x y iy]
  (if (< (bit-and (-hi x) 0x7fffffff) 0x3e400000)                 ; |x| < 2^-27
    x
    (let [z (* x x)
          v (* z x)
          r (+ 8.33333333332248946124e-03
               (* z (+ -1.98412698298579493134e-04
                       (* z (+ 2.75573137070700676789e-06 (* z (+ -2.50507602534068634195e-08 (* z 1.58969099521155010221e-10))))))))]
      (if (= iy 0)
        (+ x (* v (+ -1.66666666666666324348e-01 (* z r))))
        (- x (- (- (* z (- (* 0.5 y) (* v r))) y) (* v -1.66666666666666324348e-01)))))))

(defn -kcos
  "__kernel_cos(x, y): y is x's tail"
  [x y]
  (let [ix (bit-and (-hi x) 0x7fffffff)]
    (if (< ix 0x3e400000)                                           ; |x| < 2^-27
      1.0
      (let [z (* x x)
            r (* z (+ 4.16666666666666019037e-02
                      (* z (+ -1.38888888888741095749e-03
                              (* z (+ 2.48015872894767294178e-05
                                      (* z (+ -2.75573143513906633035e-07
                                              (* z (+ 2.08757232129817482790e-09 (* z -1.13596475577881948265e-11)))))))))))]
        (if (< ix 0x3FD33333)                                       ; |x| < 0.3
          (- 1.0 (- (* 0.5 z) (- (* z r) (* x y))))
          (let [qx (if (> ix 0x3fe90000) 0.28125 (-from-words (- ix 0x00200000) 0))
                hz (- (* 0.5 z) qx)
                a (- 1.0 qx)]
            (- a (- hz (- (* z r) (* x y))))))))))

(defn -ktan-recip
  "-1/(x + r) computed carefully (__kernel_tan's last step): z + v = x + r"
  [w x r]
  (let [z (-zlo w)
        v (- r (- z x))
        a (/ -1.0 w)
        t (-zlo a)
        s (+ 1.0 (* t z))]
    (+ t (* a (+ s (* t v))))))

(defn -ktan
  "__kernel_tan(x, y, iy) (JDK 21's): tan(x + y) for iy = 1, -1/tan(x + y) for iy = -1"
  [x y iy]
  (let [hx (-hi x)
        ix (bit-and hx 0x7fffffff)]
    (if (< ix 0x3e300000)                                           ; |x| < 2^-28
      (cond (and (= x 0) (= iy -1)) ##Inf
            (= iy 1) x
            :else (-ktan-recip (+ x y) x y))
      (let [big (>= ix 0x3FE59428)                                  ; |x| >= 0.6744
            xn (if (and big (< hx 0)) (- 0 x) x)
            yn (if (and big (< hx 0)) (- 0 y) y)
            x (if big (+ (- 7.85398163397448278999e-01 xn) (- 3.06161699786838301793e-17 yn)) x)
            y (if big 0.0 y)
            z (* x x)
            w (* z z)
            r (+ 1.33333333333201242699e-01
                 (* w (+ 2.18694882948595424599e-02
                         (* w (+ 3.59207910759131235356e-03
                                 (* w (+ 5.88041240820264096874e-04 (* w (+ 7.81794442939557092300e-05 (* w -1.85586374855275456654e-05))))))))))
            v (* z (+ 5.39682539762260521377e-02
                      (* w (+ 8.86323982359930005737e-03
                              (* w (+ 1.45620945432529025516e-03
                                      (* w (+ 2.46463134818469906812e-04 (* w (+ 7.14072491382608190305e-05 (* w 2.59073051863633712884e-05)))))))))))
            s (* z x)
            r (+ y (* z (+ (* s (+ r v)) y)))
            r (+ r (* 3.33333333333334091986e-01 s))
            w (+ x r)]
        (cond big (let [v iy
                        t (- v (* 2.0 (- x (- (/ (* w w) (+ w v)) r))))]
                    (if (< hx 0) (- 0 t) t))
              (= iy 1) w
              :else (-ktan-recip w x r))))))

;; ── fdlibm: argument reduction x - n*pi/2 (e_rem_pio2.c, k_rem_pio2.c) ───────────────────────────────────────────
(def -two-over-pi
  [0xA2F983 0x6E4E44 0x1529FC 0x2757D1 0xF534DD 0xC0DB62 0x95993C 0x439041 0xFE5163 0xABDEBB 0xC561B7 0x246E3A
   0x424DD2 0xE00649 0x2EEA09 0xD1921C 0xFE1DEB 0x1CB129 0xA73EE8 0x8235F5 0x2EBB44 0x84E99C 0x7026B4 0x5F7E41
   0x3991D6 0x398353 0x39F49C 0x845F8B 0xBDF928 0x3B1FF8 0x97FFDE 0x05980F 0xEF2F11 0x8B5A0A 0x6D1F6D 0x367ECF
   0x27CB09 0xB74F46 0x3F669E 0x5FEA2D 0x7527BA 0xC7EBE5 0xF17B3D 0x0739F7 0x8A5292 0xEA6BFB 0x5FB11F 0x8D5D08
   0x560330 0x46FC7B 0x6BABF0 0xCFBC20 0x9AF436 0x1DA9E3 0x91615E 0xE61B08 0x659985 0x5F14A0 0x68408D 0xFFD880
   0x4D7327 0x310606 0x1556CA 0x73A8C9 0x60E27B 0xC08C6B])

(def -pio2-chunks
  [1.57079625129699707031e+00 7.54978941586159635335e-08 5.39030252995776476554e-15 3.28200341580791294123e-22
   1.27065575308067607349e-29 1.22933308981111328932e-36 2.73370053816464559624e-44 2.16741683877804819444e-51])

(def -npio2-hw
  [0x3FF921FB 0x400921FB 0x4012D97C 0x401921FB 0x401F6A7A 0x4022D97C 0x4025FDBB 0x402921FB 0x402C463A 0x402F6A7A
   0x4031475C 0x4032D97C 0x40346B9C 0x4035FDBB 0x40378FDB 0x403921FB 0x403AB41B 0x403C463A 0x403DD85A 0x403F6A7A
   0x40407E4C 0x4041475C 0x4042106C 0x4042D97C 0x4043A28C 0x40446B9C 0x404534AC 0x4045FDBB 0x4046C6CB 0x40478FDB
   0x404858EB 0x404921FB])

(defn -krem-q
  "q[i] = sum over j of x[j] * f[jx + i - j], summed in fdlibm's order"
  [xs f jx i]
  (loop [j 0 fw 0.0]
    (if (> j jx) fw (recur (+ j 1) (+ fw (* (nth xs j) (nth f (- (+ jx i) j))))))))

(defn -krem-distill
  "q[jz] .. q[1] distilled into 24-bit integers iq[0] .. iq[jz-1], reversingly: [z iq], z the remaining head"
  [q jz]
  (loop [j jz z (nth q jz) iq []]
    (if (> j 0)
      (let [fw (quot (* 5.9604644775390625E-8 z) 1)]
        (recur (- j 1) (+ (nth q (- j 1)) fw) (conj iq (quot (- z (* 16777216.0 fw)) 1))))
      [z iq])))

(defn -krem-ih
  "k_rem_pio2's integer part n and its half bit ih, and 1 - q when q >= 1/2: [n z ih iq]"
  [iq jz q0 z n]
  (let [last (- jz 1)
        st (cond
             (> q0 0) (let [v (nth iq last)
                            i (bit-shift-right v (- 24 q0))
                            v (- v (bit-shift-left i (- 24 q0)))]
                        [(+ n i) (assoc iq last v) (bit-shift-right v (- 23 q0))])
             (= q0 0) [n iq (bit-shift-right (nth iq last) 23)]
             (>= z 0.5) [n iq 2]
             :else [n iq 0])
        n (nth st 0) iq (nth st 1) ih (nth st 2)]
    (if (> ih 0)
      (let [cr (loop [i 0 carry 0 iq iq]
                 (if (>= i jz)
                   [carry iq]
                   (let [j (nth iq i)]
                     (cond (not= carry 0) (recur (+ i 1) 1 (assoc iq i (- 16777215 j)))
                           (not= j 0) (recur (+ i 1) 1 (assoc iq i (- 16777216 j)))
                           :else (recur (+ i 1) 0 iq)))))
            carry (nth cr 0)
            iq (nth cr 1)
            iq (cond (= q0 1) (assoc iq last (bit-and (nth iq last) 0x7fffff))
                     (= q0 2) (assoc iq last (bit-and (nth iq last) 0x3fffff))
                     :else iq)
            z (if (= ih 2) (let [z (- 1.0 z)] (if (not= carry 0) (- z (-scalb 1.0 q0)) z)) z)]
        [(+ n 1) z ih iq])
      [n z ih iq])))

(defn -krem-pio2
  "__kernel_rem_pio2(x, e0, nx) at double precision (prec 2, jk = 4): the 24-bit pieces xs of a huge |x| (scaled by
   2^-e0) reduced by pi/2 against 2/pi's bits: [n mod 8, y0, y1]"
  [xs e0 nx]
  (let [jx (- nx 1)
        jv (let [v (quot (- e0 3) 24)] (if (< v 0) 0 v))
        q0 (- e0 (* 24 (+ jv 1)))
        f0 (loop [i 0 f []]
             (if (> i (+ jx 4)) f (recur (+ i 1) (conj f (let [j (+ (- jv jx) i)] (if (< j 0) 0.0 (nth -two-over-pi j)))))))
        qv (loop [i 0 q []] (if (> i 4) q (recur (+ i 1) (conj q (-krem-q xs f0 jx i)))))
        st (loop [jz 4 f f0 q qv]
             (let [dz (-krem-distill q jz)
                   z (-scalb (nth dz 0) q0)
                   z (- z (* 8.0 (-floor (* z 0.125))))
                   n (quot z 1)
                   r (-krem-ih (nth dz 1) jz q0 (- z n) n)
                   z (nth r 1)
                   iq (nth r 3)]
               (if (and (= z 0) (= 0 (loop [i (- jz 1) j 0] (if (< i 4) j (recur (- i 1) (bit-or j (nth iq i)))))))
                 (let [k (loop [k 1] (if (= 0 (nth iq (- 4 k))) (recur (+ k 1)) k))
                       fq (loop [i (+ jz 1) f f q q]                 ; add q[jz+1] .. q[jz+k]
                            (if (> i (+ jz k))
                              [f q]
                              (let [f (conj f (nth -two-over-pi (+ jv i)))]
                                (recur (+ i 1) f (conj q (-krem-q xs f jx i))))))]
                   (recur (+ jz k) (nth fq 0) (nth fq 1)))
                 [(nth r 0) z (nth r 2) iq jz])))
        n (nth st 0) z (nth st 1) ih (nth st 2) iq (nth st 3) jz (nth st 4)
        ch (if (= z 0)                                               ; chop off zero terms
             (loop [jz (- jz 1) q0 (- q0 24)] (if (= 0 (nth iq jz)) (recur (- jz 1) (- q0 24)) [jz q0 iq]))
             (let [z (-scalb z (- 0 q0))]                            ; break z into 24-bit pieces if necessary
               (if (>= z 16777216.0)
                 (let [fw (quot (* 5.9604644775390625E-8 z) 1)]
                   [(+ jz 1) (+ q0 24) (conj (conj iq (quot (- z (* 16777216.0 fw)) 1)) fw)])
                 [jz q0 (conj iq (quot z 1))])))
        jz (nth ch 0) q0 (nth ch 1) iq (nth ch 2)
        qs (loop [i jz fw (-scalb 1.0 q0) qs (vec (repeat (+ jz 1) 0.0))]
             (if (< i 0) qs (recur (- i 1) (* fw 5.9604644775390625E-8) (assoc qs i (* fw (nth iq i))))))
        fq (loop [i jz fq []]
             (if (< i 0)
               fq
               (recur (- i 1)
                      (conj fq (loop [k 0 fw 0.0]
                                 (if (or (> k 4) (> k (- jz i)))
                                   fw
                                   (recur (+ k 1) (+ fw (* (nth -pio2-chunks k) (nth qs (+ i k)))))))))))
        fw (loop [i jz fw 0.0] (if (< i 0) fw (recur (- i 1) (+ fw (nth fq i)))))
        y0 (if (= ih 0) fw (- 0 fw))
        fw (loop [i 1 fw (- (nth fq 0) fw)] (if (> i jz) fw (recur (+ i 1) (+ fw (nth fq i)))))
        y1 (if (= ih 0) fw (- 0 fw))]
    [(bit-and n 7) y0 y1]))

(defn -rem-pio2
  "__ieee754_rem_pio2(x): [n y0 y1] with x - n*pi/2 = y0 + y1 and |y0 + y1| <= pi/4"
  [x]
  (let [hx (-hi x)
        ix (bit-and hx 0x7fffffff)]
    (cond
      (<= ix 0x3fe921fb) [0 x 0.0]
      (< ix 0x4002d97c)                                             ; |x| < 3pi/4: n = +-1
        (if (> hx 0)
          (let [z (- x 1.57079632673412561417e+00)]
            (if (not= ix 0x3ff921fb)
              (let [y0 (- z 6.07710050650619224932e-11)] [1 y0 (- (- z y0) 6.07710050650619224932e-11)])
              (let [z (- z 6.07710050630396597660e-11)
                    y0 (- z 2.02226624879595063154e-21)]
                [1 y0 (- (- z y0) 2.02226624879595063154e-21)])))
          (let [z (+ x 1.57079632673412561417e+00)]
            (if (not= ix 0x3ff921fb)
              (let [y0 (+ z 6.07710050650619224932e-11)] [-1 y0 (+ (- z y0) 6.07710050650619224932e-11)])
              (let [z (+ z 6.07710050630396597660e-11)
                    y0 (+ z 2.02226624879595063154e-21)]
                [-1 y0 (+ (- z y0) 2.02226624879595063154e-21)]))))
      (<= ix 0x413921fb)                                            ; |x| <= 2^19 * pi/2: medium
        (let [t (-fabs x)
              n (quot (+ (* t 6.36619772367581382433e-01) 0.5) 1)
              fn n
              r (- t (* fn 1.57079632673412561417e+00))
              w (* fn 6.07710050650619224932e-11)
              rw (if (and (< n 32) (not= ix (nth -npio2-hw (- n 1))))
                   [r w (- r w)]
                   (let [j (bit-shift-right ix 20)
                         y0 (- r w)
                         i (- j (bit-and (bit-shift-right (-hi y0) 20) 0x7ff))]
                     (if (> i 16)                                   ; a second iteration, good to 118 bits
                       (let [t r
                             w (* fn 6.07710050630396597660e-11)
                             r (- t w)
                             w (- (* fn 2.02226624879595063154e-21) (- (- t r) w))
                             y0 (- r w)
                             i (- j (bit-and (bit-shift-right (-hi y0) 20) 0x7ff))]
                         (if (> i 49)                               ; a third, 151 bits
                           (let [t r
                                 w (* fn 2.02226624871116645580e-21)
                                 r (- t w)
                                 w (- (* fn 8.47842766036889956997e-32) (- (- t r) w))]
                             [r w (- r w)])
                           [r w y0]))
                       [r w y0])))
              r (nth rw 0) w (nth rw 1) y0 (nth rw 2)
              y1 (- (- r y0) w)]
          (if (< hx 0) [(- 0 n) (- 0 y0) (- 0 y1)] [n y0 y1]))
      (>= ix 0x7ff00000) [0 ##NaN ##NaN]
      :else                                                         ; huge: the 2/pi bits of k_rem_pio2
        (let [e0 (- (bit-shift-right ix 20) 1046)
              z (* (-fabs x) (-pow2 (- 0 e0)))                      ; |x| scaled into [2^23, 2^24)
              t0 (quot z 1)
              z (* (- z t0) 16777216.0)
              t1 (quot z 1)
              t2 (* (- z t1) 16777216.0)
              nx (cond (not= t2 0) 3 (not= t1 0) 2 :else 1)
              r (-krem-pio2 [t0 t1 t2] e0 nx)]
          (if (< hx 0) [(- 0 (nth r 0)) (- 0 (nth r 1)) (- 0 (nth r 2))] r)))))

(defn -sin
  [x]
  (let [ix (bit-and (-hi x) 0x7fffffff)]
    (cond (<= ix 0x3fe921fb) (-ksin x 0.0 0)
          (>= ix 0x7ff00000) ##NaN
          :else (let [r (-rem-pio2 x)
                      m (bit-and (nth r 0) 3)
                      y0 (nth r 1) y1 (nth r 2)]
                  (cond (= m 0) (-ksin y0 y1 1)
                        (= m 1) (-kcos y0 y1)
                        (= m 2) (- 0 (-ksin y0 y1 1))
                        :else (- 0 (-kcos y0 y1)))))))

(defn -cos
  [x]
  (let [ix (bit-and (-hi x) 0x7fffffff)]
    (cond (<= ix 0x3fe921fb) (-kcos x 0.0)
          (>= ix 0x7ff00000) ##NaN
          :else (let [r (-rem-pio2 x)
                      m (bit-and (nth r 0) 3)
                      y0 (nth r 1) y1 (nth r 2)]
                  (cond (= m 0) (-kcos y0 y1)
                        (= m 1) (- 0 (-ksin y0 y1 1))
                        (= m 2) (- 0 (-kcos y0 y1))
                        :else (-ksin y0 y1 1))))))

(defn -tan
  [x]
  (let [ix (bit-and (-hi x) 0x7fffffff)]
    (cond (<= ix 0x3fe921fb) (-ktan x 0.0 1)
          (>= ix 0x7ff00000) ##NaN
          :else (let [r (-rem-pio2 x)]
                  (-ktan (nth r 1) (nth r 2) (- 1 (* 2 (bit-and (nth r 0) 1))))))))

;; ── fdlibm: inverse trigonometric functions (e_asin.c, e_acos.c, s_atan.c, e_atan2.c) ────────────────────────────
(defn -asin-pq
  "the rational R(t) = p/q of e_asin.c / e_acos.c: [p q]"
  [t]
  [(* t (+ 1.66666666666666657415e-01
           (* t (+ -3.25565818622400915405e-01
                   (* t (+ 2.01212532134862925881e-01
                           (* t (+ -4.00555345006794114027e-02 (* t (+ 7.91534994289814532176e-04 (* t 3.47933107596021167570e-05)))))))))))
   (+ 1.0 (* t (+ -2.40339491173441421878e+00 (* t (+ 2.02094576023350569471e+00 (* t (+ -6.88283971605453293030e-01 (* t 7.70381505559019352791e-02))))))))])

(defn -asin
  [x]
  (let [hx (-hi x)
        ix (bit-and hx 0x7fffffff)]
    (cond
      (>= ix 0x3ff00000)                                            ; |x| >= 1
        (if (and (= ix 0x3ff00000) (= 0 (-lo x)))
          (+ (* x 1.57079632679489655800e+00) (* x 6.12323399573676603587e-17))
          ##NaN)
      (< ix 0x3fe00000)                                             ; |x| < 0.5
        (if (< ix 0x3e400000)
          x
          (let [t (* x x) pq (-asin-pq t) w (/ (nth pq 0) (nth pq 1))] (+ x (* x w))))
      :else
        (let [w (- 1.0 (-fabs x))
              t (* w 0.5)
              pq (-asin-pq t)
              p (nth pq 0) q (nth pq 1)
              s (-sqrt t)
              t (if (>= ix 0x3FEF3333)                              ; |x| > 0.975
                  (let [w (/ p q)] (- 1.57079632679489655800e+00 (- (* 2.0 (+ s (* s w))) 6.12323399573676603587e-17)))
                  (let [w (-zlo s)
                        c (/ (- t (* w w)) (+ s w))
                        r (/ p q)
                        p (- (* (* 2.0 s) r) (- 6.12323399573676603587e-17 (* 2.0 c)))
                        q (- 7.85398163397448278999e-01 (* 2.0 w))]
                    (- 7.85398163397448278999e-01 (- p q))))]
          (if (> hx 0) t (- 0 t))))))

(defn -acos
  [x]
  (let [hx (-hi x)
        ix (bit-and hx 0x7fffffff)]
    (cond
      (>= ix 0x3ff00000)
        (if (and (= ix 0x3ff00000) (= 0 (-lo x)))
          (if (> hx 0) 0.0 (+ 3.141592653589793 (* 2.0 6.12323399573676603587e-17)))
          ##NaN)
      (< ix 0x3fe00000)
        (if (<= ix 0x3c600000)
          (+ 1.57079632679489655800e+00 6.12323399573676603587e-17)
          (let [z (* x x) pq (-asin-pq z) r (/ (nth pq 0) (nth pq 1))]
            (- 1.57079632679489655800e+00 (- x (- 6.12323399573676603587e-17 (* x r))))))
      (< hx 0)                                                      ; x < -0.5
        (let [z (* (+ 1.0 x) 0.5)
              pq (-asin-pq z)
              s (-sqrt z)
              r (/ (nth pq 0) (nth pq 1))
              w (- (* r s) 6.12323399573676603587e-17)]
          (- 3.141592653589793 (* 2.0 (+ s w))))
      :else                                                         ; x > 0.5
        (let [z (* (- 1.0 x) 0.5)
              s (-sqrt z)
              df (-zlo s)
              c (/ (- z (* df df)) (+ s df))
              pq (-asin-pq z)
              r (/ (nth pq 0) (nth pq 1))
              w (+ (* r s) c)]
          (* 2.0 (+ df w))))))

(def -atanhi [4.63647609000806093515e-01 7.85398163397448278999e-01 9.82793723247329054082e-01 1.57079632679489655800e+00])
(def -atanlo [2.26987774529616870924e-17 3.06161699786838301793e-17 1.39033110312309984516e-17 6.12323399573676603587e-17])

(defn -atan
  [x]
  (let [hx (-hi x)
        ix (bit-and hx 0x7fffffff)]
    (cond
      (>= ix 0x44100000)                                            ; |x| >= 2^66
        (cond (NaN? x) x
              (> hx 0) (+ 1.57079632679489655800e+00 6.12323399573676603587e-17)
              :else (- -1.57079632679489655800e+00 6.12323399573676603587e-17))
      (and (< ix 0x3fdc0000) (< ix 0x3e200000)) x                  ; |x| < 2^-29
      :else
        (let [r (if (< ix 0x3fdc0000)                               ; |x| < 0.4375
                  [-1 x]
                  (let [x (-fabs x)]
                    (cond (< ix 0x3fe60000) [0 (/ (- (* 2.0 x) 1.0) (+ 2.0 x))]
                          (< ix 0x3ff30000) [1 (/ (- x 1.0) (+ x 1.0))]
                          (< ix 0x40038000) [2 (/ (- x 1.5) (+ 1.0 (* 1.5 x)))]
                          :else [3 (/ -1.0 x)])))
              id (nth r 0)
              x (nth r 1)
              z (* x x)
              w (* z z)
              s1 (* z (+ 3.33333333333329318027e-01
                         (* w (+ 1.42857142725034663711e-01
                                 (* w (+ 9.09088713343650656196e-02
                                         (* w (+ 6.66107313738753120669e-02 (* w (+ 4.97687799461593236017e-02 (* w 1.62858201153657823623e-02)))))))))))
              s2 (* w (+ -1.99999999998764832476e-01
                         (* w (+ -1.11111104054623557880e-01
                                 (* w (+ -7.69187620504482999495e-02 (* w (+ -5.83357013379057348645e-02 (* w -3.65315727442169155270e-02)))))))))]
          (if (< id 0)
            (- x (* x (+ s1 s2)))
            (let [z (- (nth -atanhi id) (- (- (* x (+ s1 s2)) (nth -atanlo id)) x))]
              (if (< hx 0) (- 0 z) z)))))))

(defn -atan2
  [y x]
  (if (or (NaN? x) (NaN? y))
    ##NaN
    (let [wx (-words x) hx (nth wx 0) lx (nth wx 1) ix (bit-and hx 0x7fffffff)
          wy (-words y) hy (nth wy 0) ly (nth wy 1) iy (bit-and hy 0x7fffffff)]
      (if (and (= hx 0x3ff00000) (= lx 0))                         ; x = 1.0
        (-atan y)
        (let [m (+ (if (< hy 0) 1 0) (if (< hx 0) 2 0))]           ; 2*sign(x) + sign(y)
          (cond
            (and (= iy 0) (= ly 0))                                 ; y = 0
              (cond (< m 2) y (= m 2) 3.141592653589793 :else -3.141592653589793)
            (and (= ix 0) (= lx 0))                                 ; x = 0
              (if (< hy 0) -1.5707963267948966 1.5707963267948966)
            (= ix 0x7ff00000)                                       ; x = INF
              (if (= iy 0x7ff00000)
                (cond (= m 0) 0.7853981633974483 (= m 1) -0.7853981633974483 (= m 2) 2.356194490192345
                      :else -2.356194490192345)
                (cond (= m 0) 0.0 (= m 1) -nz (= m 2) 3.141592653589793 :else -3.141592653589793))
            (= iy 0x7ff00000) (if (< hy 0) -1.5707963267948966 1.5707963267948966)
            :else
              (let [k (bit-shift-right (- iy ix) 20)
                    z (cond (> k 60) (+ 1.5707963267948966 (* 0.5 1.2246467991473531772E-16))
                            (and (< hx 0) (< k -60)) 0.0
                            :else (-atan (-fabs (/ y x))))]
                (cond (= m 0) z
                      (= m 1) (-neg z)
                      (= m 2) (- 3.141592653589793 (- z 1.2246467991473531772E-16))
                      :else (- (- z 1.2246467991473531772E-16) 3.141592653589793)))))))))

;; ── fdlibm: exponential and logarithms (e_exp.c, e_log.c, e_log10.c, s_log1p.c, s_expm1.c) ──────────────────────
(defn -exp
  [x]
  (let [hx0 (-hi x)
        neg (< hx0 0)
        hx (bit-and hx0 0x7fffffff)]
    (cond
      (>= hx 0x7ff00000) (if (or (NaN? x) (not neg)) x 0.0)
      (and (>= hx 0x40862E42) (> x 7.09782712893383973096e+02)) ##Inf
      (and (>= hx 0x40862E42) (< x -7.45133219101941108420e+02)) 0.0
      (and (<= hx 0x3fd62e42) (< hx 0x3e300000)) (+ 1.0 x)          ; |x| < 2^-28
      :else
      (let [r (if (> hx 0x3fd62e42)                                 ; |x| > 0.5 ln2: reduce
                (if (< hx 0x3FF0A2B2)                               ; and < 1.5 ln2
                  (let [hi (if neg (+ x 6.93147180369123816490e-01) (- x 6.93147180369123816490e-01))
                        lo (if neg -1.90821492927058770002e-10 1.90821492927058770002e-10)]
                    [(if neg -1 1) hi lo (- hi lo)])
                  (let [k (quot (+ (* 1.44269504088896338700e+00 x) (if neg -0.5 0.5)) 1)
                        hi (- x (* k 6.93147180369123816490e-01))
                        lo (* k 1.90821492927058770002e-10)]
                    [k hi lo (- hi lo)]))
                [0 0.0 0.0 x])
            k (nth r 0) hi (nth r 1) lo (nth r 2) x (nth r 3)
            t (* x x)
            c (- x (* t (+ 1.66666666666666019037e-01
                           (* t (+ -2.77777777770155933842e-03
                                   (* t (+ 6.61375632143793436117e-05 (* t (+ -1.65339022054652515390e-06 (* t 4.13813679705723846039e-08))))))))))]
        (if (= k 0)
          (- 1.0 (- (/ (* x c) (- c 2.0)) x))
          (let [y (- 1.0 (- (- lo (/ (* x c) (- 2.0 c))) hi))]
            (if (>= k -1021)
              (-ldexp y k)
              (* (* y (-pow2 (+ k 1000))) 9.332636185032189E-302))))))))

(defn -log
  [x]
  (cond
    (NaN? x) x
    (= x 0) ##-Inf
    (< x 0) ##NaN
    (= x ##Inf) x
    :else
    (let [em (-bexp x)
          hx (quot (* (- (nth em 1) 1.0) 1048576.0) 1)              ; the fraction's top 20 bits
          i (bit-and (+ hx 0x95f64) 0x100000)                       ; normalize x or x/2 into [sqrt(2)/2, sqrt(2))
          k (if (= i 0) (nth em 0) (+ (nth em 0) 1))
          f (- (if (= i 0) (nth em 1) (* 0.5 (nth em 1))) 1.0)]
      (if (< (bit-and 0x000fffff (+ 2 hx)) 3)                       ; |f| < 2^-20
        (if (= f 0)
          (if (= k 0) 0.0 (+ (* k 6.93147180369123816490e-01) (* k 1.90821492927058770002e-10)))
          (let [r (* (* f f) (- 0.5 (* 0.33333333333333333 f)))]
            (if (= k 0)
              (- f r)
              (- (* k 6.93147180369123816490e-01) (- (- r (* k 1.90821492927058770002e-10)) f)))))
        (let [s (/ f (+ 2.0 f))
              z (* s s)
              w (* z z)
              t1 (* w (+ 3.999999999940941908e-01 (* w (+ 2.222219843214978396e-01 (* w 1.531383769920937332e-01)))))
              t2 (* z (+ 6.666666666666735130e-01 (* w (+ 2.857142874366239149e-01 (* w (+ 1.818357216161805012e-01 (* w 1.479819860511658591e-01)))))))
              i (bit-or (- hx 0x6147a) (- 0x6b851 hx))
              r (+ t2 t1)]
          (if (> i 0)
            (let [hfsq (* (* 0.5 f) f)]
              (if (= k 0)
                (- f (- hfsq (* s (+ hfsq r))))
                (- (* k 6.93147180369123816490e-01) (- (- hfsq (+ (* s (+ hfsq r)) (* k 1.90821492927058770002e-10))) f))))
            (if (= k 0)
              (- f (* s (- f r)))
              (- (* k 6.93147180369123816490e-01) (- (- (* s (- f r)) (* k 1.90821492927058770002e-10)) f)))))))))

(defn -log10
  [x]
  (cond
    (NaN? x) x
    (= x 0) ##-Inf
    (< x 0) ##NaN
    (= x ##Inf) x
    :else
    (let [em (-bexp x)
          k (nth em 0)
          i (if (< k 0) 1 0)
          y (+ k i)
          z (+ (* y 3.69423907715893078616e-13) (* 4.34294481903251816668e-01 (-log (if (= i 1) (* 0.5 (nth em 1)) (nth em 1)))))]
      (+ z (* y 3.01029995663611771306e-01)))))

(defn -log1p
  [x]
  (let [hx (-hi x)
        ax (bit-and hx 0x7fffffff)]
    (cond
      (and (< hx 0x3FDA827A) (>= ax 0x3ff00000)) (if (= x -1.0) ##-Inf ##NaN)    ; x <= -1
      (and (< hx 0x3FDA827A) (< ax 0x3e200000)) (if (< ax 0x3c900000) x (- x (* (* x x) 0.5)))
      (>= hx 0x7ff00000) x
      :else
      (let [small (and (< hx 0x3FDA827A) (or (> hx 0) (<= hx -1076707645)))      ; -0.2929 < x < 0.41422 (0xbfd2bec3)
            st (if small
                 [0 0.0 x 1]
                 (let [bigx (>= hx 0x43400000)
                       u (if bigx x (+ 1.0 x))
                       em (-bexp u)
                       k (nth em 0)
                       c (if bigx 0.0 (/ (if (> k 0) (- 1.0 (- u x)) (- x (- u 1.0))) u))
                       hu (quot (* (- (nth em 1) 1.0) 1048576.0) 1)]
                   (if (< hu 0x6a09e)
                     [k c (- (nth em 1) 1.0) hu]
                     [(+ k 1) c (- (* 0.5 (nth em 1)) 1.0) (bit-shift-right (- 0x00100000 hu) 2)])))
            k (nth st 0) c (nth st 1) f (nth st 2) hu (nth st 3)
            hfsq (* (* 0.5 f) f)]
        (if (= hu 0)                                                ; |f| < 2^-20
          (if (= f 0)
            (if (= k 0) 0.0 (let [c (+ c (* k 1.90821492927058770002e-10))] (+ (* k 6.93147180369123816490e-01) c)))
            (let [r (* hfsq (- 1.0 (* 0.66666666666666666 f)))]
              (if (= k 0)
                (- f r)
                (- (* k 6.93147180369123816490e-01) (- (- r (+ (* k 1.90821492927058770002e-10) c)) f)))))
          (let [s (/ f (+ 2.0 f))
                z (* s s)
                r (* z (+ 6.666666666666735130e-01
                          (* z (+ 3.999999999940941908e-01
                                  (* z (+ 2.857142874366239149e-01
                                          (* z (+ 2.222219843214978396e-01
                                                  (* z (+ 1.818357216161805012e-01 (* z (+ 1.531383769920937332e-01 (* z 1.479819860511658591e-01)))))))))))))]
            (if (= k 0)
              (- f (- hfsq (* s (+ hfsq r))))
              (- (* k 6.93147180369123816490e-01) (- (- hfsq (+ (* s (+ hfsq r)) (+ (* k 1.90821492927058770002e-10) c))) f)))))))))

(defn -expm1
  [x]
  (let [hx0 (-hi x)
        neg (< hx0 0)
        hx (bit-and hx0 0x7fffffff)]
    (cond
      (>= hx 0x7ff00000) (if (or (NaN? x) (not neg)) x -1.0)
      (and (>= hx 0x40862E42) (> x 7.09782712893383973096e+02)) ##Inf
      (and (>= hx 0x4043687A) neg) -1.0                             ; x < -56 ln2
      (and (<= hx 0x3fd62e42) (< hx 0x3c900000)) x                  ; |x| < 2^-54
      :else
      (let [r (if (> hx 0x3fd62e42)                                 ; |x| > 0.5 ln2: reduce
                (let [kh (if (< hx 0x3FF0A2B2)
                           (if neg
                             [-1 (+ x 6.93147180369123816490e-01) -1.90821492927058770002e-10]
                             [1 (- x 6.93147180369123816490e-01) 1.90821492927058770002e-10])
                           (let [k (quot (+ (* 1.44269504088896338700e+00 x) (if neg -0.5 0.5)) 1)]
                             [k (- x (* k 6.93147180369123816490e-01)) (* k 1.90821492927058770002e-10)]))
                      hi (nth kh 1) lo (nth kh 2)
                      xr (- hi lo)]
                  [(nth kh 0) xr (- (- hi xr) lo)])
                [0 x 0.0])
            k (nth r 0) x (nth r 1) c (nth r 2)
            hfx (* 0.5 x)
            hxs (* x hfx)
            r1 (+ 1.0 (* hxs (+ -3.33333333333331316428e-02
                                (* hxs (+ 1.58730158725481460165e-03
                                          (* hxs (+ -7.93650757867487942473e-05 (* hxs (+ 4.00821782732936239552e-06 (* hxs -2.01099218183624371326e-07))))))))))
            t (- 3.0 (* r1 hfx))
            e (* hxs (/ (- r1 t) (- 6.0 (* x t))))]
        (if (= k 0)
          (- x (- (* x e) hxs))
          (let [e (- (- (* x (- e c)) c) hxs)]
            (cond
              (= k -1) (- (* 0.5 (- x e)) 0.5)
              (= k 1) (if (< x -0.25) (* -2.0 (- e (+ x 0.5))) (+ 1.0 (* 2.0 (- x e))))
              (or (<= k -2) (> k 56)) (- (-ldexp (- 1.0 (- e x)) k) 1.0)
              (< k 20) (-ldexp (- (- 1.0 (-pow2 (- 0 k))) (- e x)) k)
              :else (-ldexp (+ (- x (+ e (-pow2 (- 0 k)))) 1.0) k))))))))

;; ── fdlibm: hyperbolic functions (e_sinh.c, e_cosh.c, s_tanh.c) ───────────────────────────────────────────────────
(defn -sinh
  [x]
  (let [jx (-hi x)
        ix (bit-and jx 0x7fffffff)
        h (if (< jx 0) -0.5 0.5)]
    (cond
      (>= ix 0x7ff00000) x
      (< ix 0x40360000)                                             ; |x| < 22
        (if (< ix 0x3e300000)
          x
          (let [t (-expm1 (-fabs x))]
            (if (< ix 0x3ff00000)
              (* h (- (* 2.0 t) (/ (* t t) (+ t 1.0))))
              (* h (+ t (/ t (+ t 1.0)))))))
      (< ix 0x40862E42) (* h (-exp (-fabs x)))
      (or (< ix 0x408633CE) (and (= ix 0x408633CE) (<= (-lo x) 2411329661)))     ; 0x8fb9f87d
        (let [w (-exp (* 0.5 (-fabs x))) t (* h w)] (* t w))
      :else (* x 1.0e307))))

(defn -cosh
  [x]
  (let [ix (bit-and (-hi x) 0x7fffffff)]
    (cond
      (>= ix 0x7ff00000) (* x x)
      (< ix 0x3fd62e43)                                             ; |x| < 0.5 ln2
        (let [t (-expm1 (-fabs x)) w (+ 1.0 t)]
          (if (< ix 0x3c800000) w (+ 1.0 (/ (* t t) (+ w w)))))
      (< ix 0x40360000) (let [t (-exp (-fabs x))] (+ (* 0.5 t) (/ 0.5 t)))
      (< ix 0x40862E42) (* 0.5 (-exp (-fabs x)))
      (or (< ix 0x408633CE) (and (= ix 0x408633CE) (<= (-lo x) 2411329661)))
        (let [w (-exp (* 0.5 (-fabs x))) t (* 0.5 w)] (* t w))
      :else ##Inf)))

(defn -tanh
  [x]
  (let [jx (-hi x)
        ix (bit-and jx 0x7fffffff)]
    (cond
      (>= ix 0x7ff00000) (cond (NaN? x) x (>= jx 0) 1.0 :else -1.0)
      (< ix 0x3c800000) (if (= x 0) x (* x (+ 1.0 x)))             ; |x| < 2^-55
      :else
        (let [z (cond (>= ix 0x40360000) 1.0                        ; |x| >= 22
                      (>= ix 0x3ff00000) (let [t (-expm1 (* 2.0 (-fabs x)))] (- 1.0 (/ 2.0 (+ t 2.0))))
                      :else (let [t (-expm1 (* -2.0 (-fabs x)))] (/ (- 0 t) (+ t 2.0))))]
          (if (>= jx 0) z (-neg z))))))

;; ── fdlibm: cube root and hypotenuse (JDK 21's s_cbrt, e_hypot) ──────────────────────────────────────────────────
(defn -cbrt
  [x]
  (if (or (= x 0) (NaN? x) (= x ##Inf) (= x ##-Inf))
    x
    (let [sign (if (< x 0) -1.0 1.0)
          x (-fabs x)
          t (if (< x 2.2250738585072014E-308)                       ; subnormal: rough cbrt to 5 bits
              (let [t (* 1.8014398509481984E16 x) w (-words t)]
                (-from-words (+ (quot (nth w 0) 3) 696219795) (nth w 1)))
              (-from-words (+ (quot (-hi x) 3) 715094163) 0))
          r (/ (* t t) x)                                           ; new cbrt to 23 bits
          s (+ 5.42857142857142815906e-01 (* r t))
          t (* t (+ 3.57142857142857150787e-01 (/ 1.60714285714285720630e+00 (+ (+ s 1.41428571428571436819e+00) (/ -7.05306122448979611050e-01 s)))))
          t (-zlo t)                                                ; chopped to 20 bits and made larger than cbrt(x)
          t (-from-words (+ (-hi t) 1) 0)
          s (* t t)                                                 ; one Newton step to 53 bits
          r (/ x s)
          w (+ t t)
          r (/ (- r t) (+ w r))
          t (+ t (* t r))]
      (* sign t))))

(defn -hypot
  [x y]
  (let [a (-fabs x) b (-fabs y)]
    (cond
      (or (= a ##Inf) (= b ##Inf)) ##Inf
      (or (NaN? a) (NaN? b)) ##NaN
      :else
      (let [sw (> b a)
            a0 (if sw b a)
            b0 (if sw a b)
            ha (-hi a0)
            hb (-hi b0)]
        (if (> (- ha hb) 0x3c00000)                                 ; a/b > 2^60
          (+ a0 b0)
          (let [s1 (if (> a0 3.2733937296446915E150)                ; a > ~2^500: scale by 2^-600
                     [(* a0 2.409919865102884E-181) (* b0 2.409919865102884E-181) (- ha 0x25800000) (- hb 0x25800000) 600]
                     [a0 b0 ha hb 0])
                b1 (nth s1 1)]
            (if (and (< b1 3.054936363499605E-151) (< b1 2.2250738585072014E-308) (= b1 0))
              (nth s1 0)
              (let [s2 (if (< b1 3.054936363499605E-151)            ; b < 2^-500
                         (if (< b1 2.2250738585072014E-308)          ; subnormal b: scale by 2^1022 (ha, hb unchanged)
                           [(* (nth s1 0) 4.49423283715579E307) (* b1 4.49423283715579E307) (nth s1 2) (nth s1 3) (- (nth s1 4) 1022)]
                           [(* (nth s1 0) 4.149515568880993E180) (* b1 4.149515568880993E180)
                            (+ (nth s1 2) 0x25800000) (+ (nth s1 3) 0x25800000) (- (nth s1 4) 600)])
                         s1)
                    a (nth s2 0) b (nth s2 1) ha (nth s2 2) hb (nth s2 3) k (nth s2 4)
                    w (- a b)
                    w (if (> w b)
                        (let [t1 (-from-words ha 0)
                              t2 (- a t1)]
                          (-sqrt (- (* t1 t1) (- (* b (- 0 b)) (* t2 (+ a t1))))))
                        (let [a (+ a a)
                              y1 (-from-words hb 0)
                              y2 (- b y1)
                              t1 (-from-words (+ ha 0x00100000) 0)
                              t2 (- a t1)]
                          (-sqrt (- (* t1 y1) (- (* w (- 0 w)) (+ (* t1 y2) (* t2 b)))))))]
                (if (not= k 0) (* (-pow2 k) w) w)))))))))

;; ── fdlibm: power (JDK 21's e_pow) ────────────────────────────────────────────────────────────────────────────────
(defn -pow-log2-near1
  "log2(xa) as t1 + t2 for |1 - xa| <= 2^-20 (the huge-y path): x - x^2/2 + x^3/3 - x^4/4"
  [xa]
  (let [t (- xa 1.0)
        w (* (* t t) (- 0.5 (* t (- 0.3333333333333333333333 (* t 0.25)))))
        u (* 1.44269502162933349609e+00 t)
        v (- (* t 1.92596299112661746887e-08) (* w 1.44269504088896338700e+00))
        t1 (-zlo (+ u v))]
    [t1 (- v (- t1 u))]))

(defn -pow-log2
  "log2(xa) as t1 + t2, t1 with its low word clear (e_pow.c's extra-precise log)"
  [xa]
  (let [em (-bexp xa)
        m (nth em 1)
        j (quot (* (- m 1.0) 1048576.0) 1)
        big (>= j 0xBB67A)
        k (if (and (> j 0x3988E) (not big)) 1 0)                    ; 0: |x| < sqrt(3/2), 1: < sqrt(3)
        n (if big (+ (nth em 0) 1) (nth em 0))
        ix (if big (- (bit-or j 0x3ff00000) 0x00100000) (bit-or j 0x3ff00000))
        xa (if big (* 0.5 m) m)
        bp (if (= k 0) 1.0 1.5)
        dph (if (= k 0) 0.0 5.84962487220764160156e-01)
        dpl (if (= k 0) 0.0 1.35003920212974897128e-08)
        u (- xa bp)
        v (/ 1.0 (+ xa bp))
        ss (* u v)
        sh (-zlo ss)
        th (-from-words (+ (+ (bit-or (bit-shift-right ix 1) 0x20000000) 0x00080000) (bit-shift-left k 18)) 0)
        tl (- xa (- th bp))
        sl (* v (- (- u (* sh th)) (* sh tl)))
        s2 (* ss ss)
        r (* (* s2 s2) (+ 5.99999999999994648725e-01
                          (* s2 (+ 4.28571428578550184252e-01
                                   (* s2 (+ 3.33333329818377432918e-01
                                            (* s2 (+ 2.72728123808534006489e-01 (* s2 (+ 2.30660745775561754067e-01 (* s2 2.06975017800338417784e-01)))))))))))
        r (+ r (* sl (+ sh ss)))
        s2 (* sh sh)
        th (-zlo (+ (+ 3.0 s2) r))
        tl (- r (- (- th 3.0) s2))
        u (* sh th)
        v (+ (* sl th) (* tl ss))
        ph (-zlo (+ u v))
        pl (- v (- ph u))
        zh (* 9.61796700954437255859e-01 ph)
        zl (+ (+ (* -7.02846165095275826516e-09 ph) (* pl 9.61796693925975554329e-01)) dpl)
        t1 (-zlo (+ (+ (+ zh zl) dph) n))]
    [t1 (- zl (- (- (- t1 n) dph) zh))]))

(defn -pow-exp2
  "s * 2^(y * (t1 + t2)), with e_pow.c's overflow and underflow thresholds"
  [y t1 t2 s]
  (let [y1 (-zlo y)
        pl (+ (* (- y y1) t1) (* y t2))
        ph (* y1 t1)
        z (+ pl ph)
        wz (-words z)
        j (nth wz 0)
        i (nth wz 1)]
    (cond
      (and (>= j 0x40900000) (or (not= 0 (bit-or (- j 0x40900000) i)) (> (+ pl 8.0085662595372944372e-17) (- z ph))))
        (* s ##Inf)
      (and (< j 0x40900000) (>= (bit-and j 0x7fffffff) 0x4090cc00)
           (or (not= 0 (bit-or (- j -1064252416) i)) (<= pl (- z ph))))         ; 0xc090cc00: z <= -1075
        (if (< s 0) -nz 0.0)
      :else
      (let [i (bit-and j 0x7fffffff)
            k (- (bit-shift-right i 20) 0x3ff)
            nt (if (> i 0x3fe00000)                                 ; |z| > 0.5: n = [z + 0.5]
                 (let [n (+ j (bit-shift-right 0x00100000 (+ k 1)))
                       k (- (bit-shift-right (bit-and n 0x7fffffff) 20) 0x3ff)
                       t (-from-words (bit-and n (- -1 (bit-shift-right 0x000fffff k))) 0)
                       n (bit-shift-right (bit-or (bit-and n 0x000fffff) 0x00100000) (- 20 k))]
                   [(if (< j 0) (- 0 n) n) t])
                 [0 0.0])
            n (nth nt 0)
            ph (- ph (nth nt 1))
            t (-zlo (+ pl ph))
            u (* t 6.93147182464599609375e-01)
            v (+ (* (- pl (- t ph)) 6.93147180559945286227e-01) (* t -1.90465429995776804525e-09))
            z (+ u v)
            w (- v (- z u))
            t (* z z)
            t1 (- z (* t (+ 1.66666666666666019037e-01
                            (* t (+ -2.77777777770155933842e-03
                                    (* t (+ 6.61375632143793436117e-05 (* t (+ -1.65339022054652515390e-06 (* t 4.13813679705723846039e-08))))))))))
            r (- (/ (* z t1) (- t1 2.0)) (+ w (* z w)))
            z (- 1.0 (- r z))
            j (+ (-hi z) (* n 1048576))
            z (if (> (bit-shift-right j 20) 0) (-ldexp z n) (-scalb z n))]
        (if (< s 0) (-neg z) z)))))

(defn -pow
  [x y]
  (let [ya (-fabs y)
        xa (-fabs x)]
    (cond
      (= y 0) 1.0
      (or (NaN? x) (NaN? y)) ##NaN
      (= y 2.0) (* x x)
      (and (= y 0.5) (>= x -1.7976931348623157E308)) (-sqrt (+ x 0.0))
      (= ya 1.0) (if (= y 1.0) x (-signed (/ 1.0 x) (< x 0)))         ; 1/-Inf is -0.0
      (= ya ##Inf) (cond (= xa 1.0) ##NaN
                         (> xa 1.0) (if (>= y 0) y 0.0)
                         :else (if (< y 0) (- 0 y) 0.0))
      :else
      (let [hx (-hi x)
            ix (bit-and hx 0x7fffffff)
            yint (cond (>= hx 0) 0
                       (>= ya 9007199254740992.0) 2                 ; |y| >= 2^53: even
                       (and (>= ya 1.0) (= ya (quot ya 1))) (- 2 (mod ya 2))
                       :else 0)]
        (cond
          (or (= xa 0) (= xa ##Inf) (= xa 1.0))
            (let [z (if (< y 0) (/ 1.0 xa) xa)]
              (cond (>= hx 0) z
                    (and (= ix 0x3ff00000) (= yint 0)) ##NaN        ; (-1)**non-int
                    (= yint 1) (-neg z)
                    :else z))
          (and (< hx 0) (= yint 0)) ##NaN                           ; (x < 0)**(non-int)
          :else
            (let [s (if (and (< hx 0) (= yint 1)) -1.0 1.0)]
              (cond
                (and (> ya 2147485695.9999995) (< xa 0.9999995231628418)) (if (< y 0) (* s ##Inf) (if (< s 0) -nz 0.0))
                (and (> ya 2147485695.9999995) (> xa 1.0000009536743162)) (if (> y 0) (* s ##Inf) (if (< s 0) -nz 0.0))
                :else (let [tt (if (> ya 2147485695.9999995) (-pow-log2-near1 xa) (-pow-log2 xa))]
                        (-pow-exp2 y (nth tt 0) (nth tt 1) s)))))))))

;; ── the long arithmetic of the *Exact family ──────────────────────────────────────────────────────────────────────
;; A ValueScript integer is a long; past 2^53 it is the nearest double (packet A2), so each check runs on the exact
;; value of the operation — its double s and the rounding error e, s + e exact — against [-2^63, 2^63 - 1].
(defn -longs!
  "the integer arguments of a long-only overloaded method, else the reflector's IllegalArgumentException"
  ([m a] (if (integer? a) a (-nomatch! m 1)))
  ([m a b] (if (and (integer? a) (integer? b)) a (-nomatch! m 2))))

(defn -long-overflow! [] (i/throw! "java.lang.ArithmeticException" "long overflow"))

(defn -in-long
  "s (with the exact value s + e) when s + e is a long, else ArithmeticException \"long overflow\""
  [s e]
  (cond (or (> s 9.223372036854775807E18) (and (= s 9.223372036854775807E18) (>= e 0))) (-long-overflow!)
        (or (< s -9.223372036854775808E18) (and (= s -9.223372036854775808E18) (< e 0))) (-long-overflow!)
        :else s))

(defn -two-sum
  "[s e]: a + b = s + e exactly (Knuth)"
  [a b]
  (let [s (+ a b) bb (- s a)]
    [s (+ (- a (- s bb)) (- b bb))]))

(defn -two-product
  "[p e]: a * b = p + e exactly (Dekker), a and b integers below 2^64"
  [a b]
  (let [p (* a b)
        sa (-split a) sb (-split b)
        ah (nth sa 0) al (nth sa 1) bh (nth sb 0) bl (nth sb 1)]
    [p (+ (+ (+ (- (* ah bh) p) (* ah bl)) (* al bh)) (* al bl))]))

;; the *Exact family over exact longs (UP1 A2: program-runtime.wat's num-addx … rows, i64 with "long overflow"): a long
;; past 2^53 is exact now, which the two-sum over doubles could not see — (addExact Long/MAX_VALUE 1) read the doubles
;; 2^63 and 1 and answered 2^63, no overflow (MEASURED on the A2 slice-2 bake)
(defn addExact [a b] (-longs! "addExact" a b) (vs.core/num-addx a b))
(defn subtractExact [a b] (-longs! "subtractExact" a b) (vs.core/num-subx a b))
(defn multiplyExact [a b] (-longs! "multiplyExact" a b) (vs.core/num-mulx a b))
(defn incrementExact [a] (-longs! "incrementExact" a) (vs.core/num-addx a 1))
(defn decrementExact [a] (-longs! "decrementExact" a) (vs.core/num-subx a 1))
(defn negateExact [a] (-longs! "negateExact" a) (vs.core/num-negx a))

(defn toIntExact
  "StrictMath.toIntExact(long): ArithmeticException \"integer overflow\" outside the int range"
  [a]
  (let [a (quot (-d a) 1)]
    (if (or (> a 2147483647) (< a -2147483648)) (i/throw! "java.lang.ArithmeticException" "integer overflow") a)))

(defn absExact
  [a]
  (-longs! "absExact" a)
  (cond (<= a -9.223372036854775808E18)
          (i/throw! "java.lang.ArithmeticException" "Overflow to represent absolute value of Long.MIN_VALUE")
        (< a 0) (- 0 a)
        :else a))

(defn multiplyFull [a b] (* (quot (-d a) 1) (quot (-d b) 1)))

(defn multiplyHigh
  "StrictMath.multiplyHigh(long, long): the high 64 bits of the 128-bit product, floor(a*b / 2^64), exactly (the
   product as p + e, Dekker's)"
  [a b]
  (let [pe (-two-product (quot (-d a) 1) (quot (-d b) 1))
        p (nth pe 0)
        e (nth pe 1)]
    ;; q = floor(p / 2^64) and r = p - q*2^64 (exact for |p| >= 2^64; below it q is -1 or 0 and only r's sign is
    ;; read); the exact product p + e lies below q*2^64 only when r + e < 0. DEFECT if-i32: no branch here answers a
    ;; bare small literal (`(if (< p 0) -1 0)` typed the whole if i32, and the sibling branch's long trapped
    ;; `integer overflow` — measured on the A6d builder chain-1, 2026-10-04)
    (let [hp (* p 5.421010862427522E-20)
          q (-floor hp)
          r (* (- hp q) 1.8446744073709552E19)]
      (if (< r (- 0 e)) (- q 1) q))))

(defn -div0! [] (i/throw! "java.lang.ArithmeticException" "/ by zero"))

(defn floorDiv
  "StrictMath.floorDiv: the quotient rounded toward negative infinity; ArithmeticException \"/ by zero\""
  [x y]
  (-longs! "floorDiv" x y)
  (cond (= y 0) (-div0!)
        (and (= y -1) (<= x -9.223372036854775808E18)) x
        :else (let [q (quot x y)] (if (and (not= (< x 0) (< y 0)) (not= (* q y) x)) (- q 1) q))))

(defn floorMod
  "StrictMath.floorMod: x - floorDiv(x, y) * y, the sign of y"
  [x y]
  (-longs! "floorMod" x y)
  (if (= y 0)
    (-div0!)
    (let [r (rem x y)] (if (and (not= r 0) (not= (< r 0) (< y 0))) (+ r y) r))))

(defn ceilDiv
  "StrictMath.ceilDiv: the quotient rounded toward positive infinity"
  [x y]
  (-longs! "ceilDiv" x y)
  (cond (= y 0) (-div0!)
        (and (= y -1) (<= x -9.223372036854775808E18)) x
        :else (let [q (quot x y)] (if (and (= (< x 0) (< y 0)) (not= (* q y) x)) (+ q 1) q))))

(defn ceilMod
  "StrictMath.ceilMod: x - ceilDiv(x, y) * y, the opposite sign of y"
  [x y]
  (-longs! "ceilMod" x y)
  (if (= y 0)
    (-div0!)
    (let [r (rem x y)] (if (and (not= r 0) (= (< r 0) (< y 0))) (- r y) r))))

(defn divideExact
  [x y]
  (-longs! "divideExact" x y)
  (cond (= y 0) (-div0!)
        (and (= y -1) (<= x -9.223372036854775808E18)) (-long-overflow!)
        :else (quot x y)))

(defn floorDivExact
  [x y]
  (if (and (= y -1) (integer? x) (<= x -9.223372036854775808E18)) (-long-overflow!) (floorDiv x y)))

(defn ceilDivExact
  [x y]
  (if (and (= y -1) (integer? x) (<= x -9.223372036854775808E18)) (-long-overflow!) (ceilDiv x y)))

;; ── the public surface: Clojure's overload rules, then the double the JDK answers ─────────────────────────────────
(defn -num! [m n x] (if (number? x) x (-nomatch! m n)))

(defn sin [a] (-dbl (-sin (-d a))))
(defn cos [a] (-dbl (-cos (-d a))))
(defn tan [a] (-dbl (-tan (-d a))))
(defn asin [a] (-dbl (-asin (-d a))))
(defn acos [a] (-dbl (-acos (-d a))))
(defn atan [a] (-dbl (-atan (-d a))))
(defn atan2 [y x] (-dbl (-atan2 (-d y) (-d x))))
(defn exp [a] (-dbl (-exp (-d a))))
(defn log [a] (-dbl (-log (-d a))))
(defn log10 [a] (-dbl (-log10 (-d a))))
(defn log1p [a] (-dbl (-log1p (-d a))))
(defn expm1 [a] (-dbl (-expm1 (-d a))))
(defn sinh [a] (-dbl (-sinh (-d a))))
(defn cosh [a] (-dbl (-cosh (-d a))))
(defn tanh [a] (-dbl (-tanh (-d a))))
(defn sqrt [a] (-dbl (-sqrt (-d a))))
(defn cbrt [a] (-dbl (-cbrt (-d a))))
(defn hypot [x y] (-dbl (-hypot (-d x) (-d y))))
(defn pow [a b] (-dbl (-pow (-d a) (-d b))))
(defn IEEEremainder [f1 f2] (-dbl (-IEEEremainder (-d f1) (-d f2))))
(defn floor [a] (-dbl (-floor (-d a))))
(defn ceil [a] (-dbl (-ceil (-d a))))
(defn rint [a] (-dbl (-rint (-d a))))

(defn toRadians
  "angdeg * DEGREES_TO_RADIANS, as the JDK"
  [angdeg]
  (let [a (-d angdeg)] (-dbl (-signed (* a 0.017453292519943295) (or (< a 0) (-negz? a))))))

(defn toDegrees
  "angrad * RADIANS_TO_DEGREES, as the JDK"
  [angrad]
  (let [a (-d angrad)] (-dbl (-signed (* a 57.29577951308232) (or (< a 0) (-negz? a))))))

(defn round [a] (-round (-num! "round" 1 a)))
(defn signum [d] (-dbl (-signum (-num! "signum" 1 d))))
(defn ulp [d] (-dbl (-ulp (-num! "ulp" 1 d))))
(defn getExponent [d] (-getExponent (-num! "getExponent" 1 d)))
(defn nextUp [d] (-dbl (-nextUp (-num! "nextUp" 1 d))))
(defn nextDown [d] (-dbl (-nextDown (-num! "nextDown" 1 d))))
(defn nextAfter [start direction] (-dbl (-nextAfter (-num! "nextAfter" 2 start) (-num! "nextAfter" 2 direction))))
(defn copySign [magnitude sign] (-dbl (-copySign (-num! "copySign" 2 magnitude) (-num! "copySign" 2 sign))))
(defn scalb [d n] (-dbl (-scalb (-num! "scalb" 2 d) (if (integer? n) n (-nomatch! "scalb" 2)))))

(defn abs
  "StrictMath.abs: a long's (Long/MIN_VALUE as itself, as the JDK) or a double's (-0.0 is 0.0)"
  [a]
  (cond (not (number? a)) (-nomatch! "abs" 1)
        (= a -9.223372036854775808E18) a                   ; Long/MIN_VALUE (past 2^31 an integer is a float box)
        (float? a) (-dbl (if (NaN? a) a (-fabs a)))
        (< a 0) (- 0 a)
        :else a))

(defn max
  "StrictMath.max: of two longs, or of doubles when either is one (NaN wins, -0.0 below 0.0)"
  [a b]
  (cond (not (and (number? a) (number? b))) (-nomatch! "max" 2)
        (or (float? a) (float? b)) (-dbl (-dmax a b))
        (>= a b) a
        :else b))

(defn min
  "StrictMath.min: of two longs, or of doubles when either is one (NaN wins, -0.0 below 0.0)"
  [a b]
  (cond (not (and (number? a) (number? b))) (-nomatch! "min" 2)
        (or (float? a) (float? b)) (-dbl (-dmin a b))
        (<= a b) a
        :else b))

(defn clamp
  "StrictMath.clamp(value, min, max) (Java 21): IllegalArgumentException when min > max (or a NaN bound)"
  [value lo hi]
  (cond
    (not (and (number? value) (number? lo) (number? hi))) (-nomatch! "clamp" 3)
    (or (float? value) (float? lo) (float? hi))
      (cond (NaN? lo) (i/throw! "java.lang.IllegalArgumentException" "min is NaN")
            (NaN? hi) (i/throw! "java.lang.IllegalArgumentException" "max is NaN")
            (or (> lo hi) (and (= lo 0) (= hi 0) (-negz? hi) (not (-negz? lo))))
              (i/throw! "java.lang.IllegalArgumentException" (str lo " > " hi))
            :else (-dbl (-dmin hi (-dmax value lo))))
    (> lo hi) (i/throw! "java.lang.IllegalArgumentException" (str lo " > " hi))
    (< value lo) lo
    (> value hi) hi
    :else value))

(def -rng (atom nil))

(defn random
  "StrictMath.random: a double in [0, 1) from the class's own java.util.Random (created on first use, as the JDK's
   holder)"
  []
  (let [g (deref -rng)
        g (if (nil? g) (reset! -rng (i/construct "java.util.Random")) g)]
    (-dbl (i/invoke g "nextDouble"))))

(i/register-class! "java.lang.StrictMath" {:super "java.lang.Object" :interfaces []})
