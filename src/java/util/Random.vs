(ns java.util.Random
  "java.util.Random — the JDK's seeded generator, bit for bit (UP1 A6c; A6-CONTRACT.md §4). The 48-bit linear
   congruential state (seed * 0x5DEECE66D + 0xB mod 2^48, the seed scrambled by ^ 0x5DEECE66D) is computed EXACTLY
   over longs, every operand split into 24-bit halves (each partial product stays below 2^50, so no step wraps);
   next(bits) (-next!), nextInt, nextInt(bound) with its rejection loop, nextInt(origin, bound), nextLong, nextDouble,
   nextFloat, nextBoolean and nextGaussian (the polar method over StrictMath sqrt / log — this file's -sqrt is IEEE
   correctly rounded, its -log a port of fdlibm's e_log.c, the algorithm StrictMath names) follow the JDK's code.
   next(bits) is protected in the JDK — Clojure's reflector cannot call it on a java.util.Random — so it is no
   registered method (registering it also made every program calling an iterator's .next load this file).

   The instance is mutable: {:vs-type \"java.util.Random\" :state <atom {:seed :gauss}>}. Random() seeds from the
   nanoTime program-runtime arm mixed with a per-program uniquifier, as the JDK does.

   nextLong is the JDK's long exactly, (next(32) << 32) + next(32), wrapping as the JDK's add does (unit N: it was
   the numeric tower's vs.core/num-mul · num-add, and (.nextLong (Random. 42)) answered -5025562857975150000, the
   nearest double). nextDouble and nextFloat are doubles, never ratios. Named limits: nextLong(bound) /
   nextLong(origin, bound) are refused; nextBytes and the streams (ints, longs, doubles) are not carried. Once A6a's
   java.lang.StrictMath lands, -sqrt / -log belong there (one implementation)." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]))

;; ── exact 48-bit arithmetic over 24-bit halves ────────────────────────────────────────────────────────────────
(def -p24 16777216)
(def -p32 4294967296)
(def -p48 281474976710656)
(def -mult-hi 1502)        ; 0x5DEECE66D >> 24
(def -mult-lo 15525485)    ; 0x5DEECE66D & 0xFFFFFF

(defn -step
  "the next 48-bit seed: (s * 0x5DEECE66D + 0xB) mod 2^48"
  [s]
  (let [sh (quot s -p24)
        sl (- s (* sh -p24))
        mid (mod (+ (* sh -mult-lo) (* sl -mult-hi)) -p24)]
    (mod (+ (* sl -mult-lo) (* mid -p24) 11) -p48)))

(defn -scramble
  "the JDK's initialScramble: (seed ^ 0x5DEECE66D) & (2^48 - 1), the seed taken as a long's low 48 bits"
  [seed]
  (let [s  (mod seed -p48)
        hi (quot s -p24)
        lo (- s (* hi -p24))]
    (+ (* (bit-xor hi -mult-hi) -p24) (bit-xor lo -mult-lo))))

(defn -next!
  "Random.next(bits): advances the seed and answers its top `bits` bits as an int"
  [this bits]
  (let [a (get this :state)
        s (-step (get (deref a) :seed))]
    (swap! a (fn [st] (assoc st :seed s)))
    (let [r (quot s (if (= bits 32) 65536 (loop [d 1 k (- 48 bits)] (if (= k 0) d (recur (* d 2) (- k 1))))))]
      (if (>= r 2147483648) (- r -p32) r))))

(defn -next-int-bounded! [this bound]
  (when (<= bound 0) (i/throw! "java.lang.IllegalArgumentException" "bound must be positive"))
  (let [r (-next! this 31)
        m (- bound 1)]
    (if (= 0 (bit-and bound m))
      (quot r (quot 2147483648 bound))
      (loop [u r]
        (let [rr (mod u bound)]
          (if (>= (+ (- u rr) m) 2147483648)
            (recur (-next! this 31))
            rr))))))

(defn -next-int-range!
  "RandomSupport.boundedNextInt (JDK 17+: Random.nextInt(origin, bound))"
  [this origin bound]
  (when (>= origin bound) (i/throw! "java.lang.IllegalArgumentException" "bound must be greater than origin"))
  (let [r (-next! this 32)
        n (- bound origin)
        m (- n 1)
        u32 (fn [x] (if (neg? x) (+ x -p32) x))]
    (cond
      (= n 2147483648) (+ (bit-and r 2147483647) origin)
      (and (< n 2147483648) (= 0 (bit-and n m))) (+ (bit-and r m) origin)
      (< n 2147483648)
        (loop [u (quot (u32 r) 2)]
          (let [rr (mod u n)]
            (if (>= (- (+ u m) rr) 2147483648)
              (recur (quot (u32 (-next! this 32)) 2))
              (+ rr origin))))
      :else (loop [x r] (if (or (< x origin) (>= x bound)) (recur (-next! this 32)) x)))))

(defn -next-double! [this]
  (let [a (-next! this 26) b (-next! this 27)]
    (/ (double (+ (* a 134217728) b)) 9007199254740992.0)))

(defn -next-long! [this]
  (let [hi (-next! this 32) lo (-next! this 32)]
    (unchecked-add (bit-shift-left hi 32) lo)))

;; ── StrictMath's sqrt and log, for nextGaussian ───────────────────────────────────────────────────────────────
(defn -pow2
  "2^n exactly, as a double"
  [n]
  (if (>= n 0)
    (loop [r 1.0 k n] (if (= k 0) r (recur (* r 2.0) (- k 1))))
    (loop [r 1.0 k n] (if (= k 0) r (recur (/ r 2.0) (+ k 1))))))

(defn -bits->double
  "the double whose IEEE-754 bit pattern is hi:lo (two 32-bit words; a positive normal number)"
  [hi lo]
  (let [e (quot hi 1048576)
        m (+ (* (mod hi 1048576) -p32) lo)]
    (* (+ 4503599627370496 m) (-pow2 (- e 1075)))))

(def -ln2-hi (-bits->double 0x3fe62e42 0xfee00000))
(def -ln2-lo (-bits->double 0x3dea39ef 0x35793c76))
(def -lg1 (-bits->double 0x3FE55555 0x55555593))
(def -lg2 (-bits->double 0x3FD99999 0x9997FA04))
(def -lg3 (-bits->double 0x3FD24924 0x94229359))
(def -lg4 (-bits->double 0x3FCC71C5 0x1D8E78AF))
(def -lg5 (-bits->double 0x3FC74664 0x96CB03DE))
(def -lg6 (-bits->double 0x3FC39A09 0xD078C69F))
(def -lg7 (-bits->double 0x3FC2F112 0xDF3E5244))

(defn -exponent
  "e with 2^e <= x < 2^(e+1), for a positive finite x"
  [x]
  ;; DEFECT i32-loop-local: float literals here — a loop local bound to a param and compared with an int literal is
  ;; specialized to i32 and traps at 2^31 (A6-STATUS.md open defect); plain 2 / 1 once the emitter is fixed
  (loop [e 0 y x]
    (cond (>= y 2.0) (recur (+ e 1) (/ y 2.0))
          (< y 1.0) (recur (- e 1) (* y 2.0))
          :else e)))

(defn -log
  "fdlibm's __ieee754_log (e_log.c) for a positive normal x: the argument reduced to 2^k (1 + f), sqrt(2)/2 <
   1 + f < sqrt(2), and log(1 + f) by its Remez polynomial in s = f / (2 + f)"
  [x]
  (let [e   (-exponent x)
        m   (/ x (-pow2 e))
        hx  (long (* (- m 1) 1048576))
        big (>= hx 0x6a09c)
        k   (if big (+ e 1) e)
        f   (- (if big (/ m 2) m) 1)
        dk  k]
    (if (< (bit-and 0xfffff (+ 2 hx)) 3)
      (if (zero? f)
        (if (= k 0) 0.0 (+ (* dk -ln2-hi) (* dk -ln2-lo)))
        (let [r (* f f (- 0.5 (* 0.33333333333333333 f)))]
          (if (= k 0) (- f r) (- (* dk -ln2-hi) (- (- r (* dk -ln2-lo)) f)))))
      (let [s  (/ f (+ 2 f))
            z  (* s s)
            w  (* z z)
            t1 (* w (+ -lg2 (* w (+ -lg4 (* w -lg6)))))
            t2 (* z (+ -lg1 (* w (+ -lg3 (* w (+ -lg5 (* w -lg7)))))))
            r  (+ t2 t1)]
        (if (and (>= hx 0x6147a) (<= hx 0x6b851))
          (let [hfsq (* 0.5 f f)]
            (if (= k 0)
              (- f (- hfsq (* s (+ hfsq r))))
              (- (* dk -ln2-hi) (- (- hfsq (+ (* s (+ hfsq r)) (* dk -ln2-lo))) f))))
          (if (= k 0)
            (- f (* s (- f r)))
            (- (* dk -ln2-hi) (- (- (* s (- f r)) (* dk -ln2-lo)) f))))))))

(defn -split
  "Veltkamp's split of a into [hi lo], each half 26 bits, hi + lo = a exactly"
  [a]
  (let [c (* 134217729 a) hi (- c (- c a))] [hi (- a hi)]))

(defn -sq-residual
  "x - y*y computed exactly (Dekker's two-product)"
  [x y]
  (let [p  (* y y)
        sp (-split y)
        yh (first sp) yl (second sp)
        e  (+ (+ (- (* yh yh) p) (* 2 yh yl)) (* yl yl))]
    (- (- x p) e)))

(defn -sqrt
  "StrictMath.sqrt (IEEE-754: correctly rounded) of a positive finite x: Newton's iteration from an exponent-halved
   start, then the last ulp fixed by the exact residual x - y*y"
  [x]
  (let [e  (-exponent x)
        h  (if (= 0 (mod e 2)) (quot e 2) (quot (- e 1) 2))
        m  (/ x (-pow2 (* 2 h)))
        y0 (loop [y (if (>= m 2) 1.5 1.2) k 0] (if (= k 8) y (recur (/ (+ y (/ m y)) 2) (+ k 1))))
        y  (* y0 (-pow2 h))
        u  (-pow2 (- (-exponent y) 52))
        r  (-sq-residual x y)]
    (cond (> r (* y u)) (+ y u)
          (<= r (- (* y u))) (- y u)
          :else y)))

(defn -next-gaussian! [this]
  (let [a (get this :state) g (get (deref a) :gauss)]
    (if (not (nil? g))
      (do (swap! a (fn [st] (assoc st :gauss nil))) g)
      (loop []
        (let [v1 (- (* 2 (-next-double! this)) 1)
              v2 (- (* 2 (-next-double! this)) 1)
              s  (+ (* v1 v1) (* v2 v2))]
          (if (or (>= s 1) (zero? s))
            (recur)
            (let [mul (-sqrt (/ (* -2 (-log s)) s))]
              (swap! a (fn [st] (assoc st :gauss (* v2 mul))))
              (* v1 mul))))))))

;; ── the class ─────────────────────────────────────────────────────────────────────────────────────────────────
(def -uniquifier (atom 8682522807148012))

(defn -new [seed]
  (i/new-object "java.util.Random" {:state (atom {:seed (-scramble seed) :gauss nil})}))

(i/register-class! "java.util.Random"
  {:super "java.lang.Object"
   :interfaces ["java.util.random.RandomGenerator" "java.io.Serializable"]
   :ctor (fn
           ([] (let [u (swap! -uniquifier (fn [x] (mod (unchecked-multiply x 1181783497) -p48)))]
                 (-new (+ (mod u -p32) (mod (arm/nanoTime) -p32)))))
           ([seed] (-new seed)))
   :methods
   {"setSeed"     (fn [this seed] (reset! (get this :state) {:seed (-scramble seed) :gauss nil}) nil)
    "nextInt"     (fn
                    ([this] (-next! this 32))
                    ([this bound] (-next-int-bounded! this bound))
                    ([this origin bound] (-next-int-range! this origin bound)))
    "nextLong"    (fn
                    ([this] (-next-long! this))
                    ([this bound] (i/throw! "java.lang.UnsupportedOperationException"
                                            "Random.nextLong(bound) is not carried"))
                    ([this origin bound] (i/throw! "java.lang.UnsupportedOperationException"
                                                   "Random.nextLong(origin, bound) is not carried")))
    "nextDouble"  (fn
                    ([this] (-next-double! this))
                    ([this bound] (* (-next-double! this) bound))
                    ([this origin bound] (+ origin (* (-next-double! this) (- bound origin)))))
    "nextFloat"   (fn [this] (/ (double (-next! this 24)) 16777216.0))
    "nextBoolean" (fn [this] (not (= 0 (-next! this 1))))
    "nextGaussian" (fn [this] (-next-gaussian! this))}})
