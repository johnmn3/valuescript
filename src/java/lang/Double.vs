(ns java.lang.Double
  "java.lang.Double — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A ValueScript float is a java.lang.Double (vs.interop/class-name-of).

     parseDouble   the JDK's grammar: clojure.core/parse-double's (Java's Double.valueOf, its correctly rounded
                   conversion) plus the hexadecimal significands it leaves out (0x1.8p1); NumberFormatException
                   \"For input string: …\" / \"empty String\" otherwise
     toString      Double.toString: the shortest digits that round-trip (the runtime's printer finds them), laid
                   out as the JDK lays them out — 1.0, 1.0E10, 1.0E-5, 4.9E-324
     bits          doubleToLongBits / longBitsToDouble on the IEEE-754 fields, every step exact, the bits a long
                   (unit N: until then the long past 2^53 was its nearest double, as an integer literal read)" {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]))

;; the constants are java.lang.Doubles (UP1 A2: DOUBLE boxes, program-runtime.wat $mk_dbl — until unit N a java.*
;; namespace compiled a float literal as the JS number it read)
(def POSITIVE_INFINITY (vs.core/rt-dbl ##Inf))
(def NEGATIVE_INFINITY (vs.core/rt-dbl ##-Inf))
;; Double/NaN: the reader reads a bare `NaN` as the NUMBER (reader.vs: cljs's global), so `(def NaN …)` is `(def ##NaN …)` — the analyzer refuses it
;; (X 2 … vs-analyze: unported form def; A6a-REPORT.md named it for A6d's lowering). The var is defined by its QUALIFIED name: the token
;; `java.lang.Double/NaN` reads as the symbol (only a bare `NaN` token is the number), and a def of this namespace's own qualified name
;; defines `NaN` here (MEASURED 2026-11-06: `(def user/zz 5)` then `zz` → 5). It was a macro before — `(defmacro def-nan …) (def-nan)`
;; — which no longer compiles: since U2.5 (one compiler) a user macro expands only through its own fn loaded into the running compiler,
;; and a library composed into a program's prelude is one `load`, in which its own defmacro is not loaded before its use (MEASURED
;; 2026-11-06, main's builder: every program naming `Double` failed with "macroexpand: the macro java.lang.Double/def-nan is not loaded").
;; MEASURED before (the c28 builder, L15-tc): `Double/NaN` read as `#object[fn]` — the unresolved-callee stub — and test.check's
;; `(def ^:private NAN Double/NaN)` held it (cljs/test_check_test.cljs)
(def java.lang.Double/NaN (vs.core/rt-dbl ##NaN))
(def MAX_VALUE (vs.core/rt-dbl 1.7976931348623157E308))
(def MIN_VALUE (vs.core/rt-dbl 4.9E-324))
(def MIN_NORMAL (vs.core/rt-dbl 2.2250738585072014E-308))
(def MAX_EXPONENT 1023)
(def MIN_EXPONENT -1022)
(def SIZE 64)
(def BYTES 8)
;; Long/TYPE and its kin: the primitive class (Clojure's `(make-array Long/TYPE 2 3)` reads the name to pick the array's kind; L09 C11)
(def TYPE (i/class-for "double"))

(defn isNaN [d] (NaN? d))
(defn isInfinite [d] (or (= d ##Inf) (= d ##-Inf)))
(defn isFinite [d] (not (or (NaN? d) (= d ##Inf) (= d ##-Inf))))

(defn neg-zero?
  "is d the double -0.0 (== and a double 1.0: Clojure's (= -0.0 0) is false, and (/ 1 0) of a long throws)"
  [d]
  (and (double? d) (== d 0) (= (/ 1.0 d) ##-Inf)))

;; ── exact binary scaling and the IEEE-754 fields ────────────────────────────────────────────────────
(defn scale2
  "x * 2^k: each step a multiplication by a power of two, so exact whenever the result is a normal double
   (or a subnormal reached in one last exact step)"
  [x k]
  ;; float literals throughout: an integer literal beside `(/ x 2)` lets the compiler type the loop variable
  ;; i32, which traps (integer overflow) past 2^31 — measured: (loop [a 3e9] (if (>= a 2) (recur (/ a 2)) a))
  (loop [x x k k]
    (cond (> k 30) (recur (* x 1073741824.0) (- k 30))
          (< k -30) (recur (/ x 1073741824.0) (+ k 30))
          (> k 0) (recur (* x 2.0) (- k 1))
          (< k 0) (recur (/ x 2.0) (+ k 1))
          :else x)))

(defn binary-exponent
  "the e with 2^e <= a < 2^(e+1), for a finite a > 0"
  [a]
  (loop [a a e 0]
    (cond (>= a 4294967296.0) (recur (/ a 4294967296.0) (+ e 32))
          (>= a 2.0) (recur (/ a 2.0) (+ e 1))
          (< a 2.3283064365386963E-10) (recur (* a 4294967296.0) (- e 32))
          (< a 1.0) (recur (* a 2.0) (- e 1))
          :else e)))

(defn double-limbs
  "the 64 bits of Double.doubleToLongBits(d) as signed limbs [hi lo] (hi in [-2^31, 2^31), lo in [0, 2^32));
   NaN is the canonical 0x7ff8000000000000"
  [d]
  (if (NaN? d)
    [2146959360 0]
    (let [neg  (or (< d 0) (neg-zero? d))
          a    (if (< d 0) (- 0 d) d)
          ;; the mantissa as a long (an integral double below 2^52, so exact): the limbs are longs, as join64's shift
          ;; reads them (unit N)
          [be mant] (cond (== a 0) [0 0]
                          (= a ##Inf) [2047 0]
                          :else (let [e (binary-exponent a)]
                                  (if (>= e -1022)
                                    [(+ e 1023) (long (* (- (scale2 a (- 0 e)) 1) 4503599627370496))]
                                    [0 (long (scale2 a 1074))])))
          mh   (quot mant n/two32)
          ml   (- mant (* mh n/two32))
          hi   (+ (* be 1048576) mh)]
      [(if neg (- hi n/two31) hi) ml])))

(defn doubleToLongBits
  "Double.doubleToLongBits: the IEEE-754 bits as a long (NaN canonical)"
  [d]
  (let [[hi lo] (double-limbs (n/number-arg! d))] (n/join64 hi lo)))

(defn doubleToRawLongBits
  "Double.doubleToRawLongBits: as doubleToLongBits (a ValueScript NaN carries no payload to keep)"
  [d]
  (doubleToLongBits d))

(defn longBitsToDouble
  "Double.longBitsToDouble: the double whose IEEE-754 bits are the long n"
  [n]
  (let [[hi lo] (n/split64 (n/number-arg! n))
        neg  (< hi 0)
        hu   (if neg (+ hi n/two31) hi)
        be   (quot hu 1048576)
        mh   (- hu (* be 1048576))
        mant (+ (* mh n/two32) lo)
        mag  (cond (= be 2047) (if (= mant 0) ##Inf ##NaN)
                   (= be 0) (scale2 (scale2 mant -52) -1022)
                   :else (scale2 (+ 1 (scale2 mant -52)) (- be 1023)))]
    (cond (NaN? mag) mag
          (and neg (== mag 0)) -0.0
          neg (n/->double (- 0 mag))
          :else (n/->double mag))))

;; ── Double.toString ──────────────────────────────────────────────────────────────────────────────────
(defn shortest-digits
  "[digits E] of the finite non-zero |d|: the shortest decimal digits that round-trip (no leading or trailing
   zeros) and the exponent E with |d| = d1.d2d3… * 10^E — read off the runtime's own shortest rendering
   (\"123.456\", \"1e+21\", \"1.5e-7\", \"0.000015\", or the JDK's \"1.0E21\")"
  [d]
  (let [s    (str (if (< d 0) (- 0 d) d))
        epos (or (clojure.string/index-of s "e") (clojure.string/index-of s "E"))
        mant (if (nil? epos) s (subs s 0 epos))
        ex   (if (nil? epos) 0
                 (let [t (subs s (+ epos 1))] (parse-long (if (clojure.string/starts-with? t "+") (subs t 1) t))))
        dot  (clojure.string/index-of mant ".")
        ip   (if (nil? dot) mant (subs mant 0 dot))
        all  (if (nil? dot) mant (str ip (subs mant (+ dot 1))))
        z    (loop [k 0] (if (and (< k (count all)) (= (subs all k (+ k 1)) "0")) (recur (+ k 1)) k))
        digs (loop [t (subs all z)]
               (if (and (> (count t) 1) (clojure.string/ends-with? t "0")) (recur (subs t 0 (- (count t) 1))) t))]
    [digs (+ (- (count ip) z 1) ex)]))

(defn two-digit-subnormal
  "[digits E] for a subnormal whose shortest rendering has one digit: the JDK (19+) then picks the two-digit
   decimal closest to the value (Double.MIN_VALUE is 4.9E-324, not 5.0E-324)"
  [a]
  (let [v (* (scale2 a 1074) 4.9406564584124654)            ;; |d| in units of 1e-324
        [v e] (loop [v v e -324] (if (>= v 10) (recur (/ v 10) (+ e 1)) [v e]))
        r (long (quot (+ (* v 10) 0.5) 1))]   ;; a long: (str 49.0) is "49.0", whose trailing-zero trim read "4"
    (if (>= r 100)
      ["1" (+ e 1)]
      [(let [t (str r)] (if (clojure.string/ends-with? t "0") (subs t 0 1) t)) e])))

(defn layout
  "the JDK's Double.toString layout of digits d1d2… and exponent E: plain within [10^-3, 10^7) — at least one
   digit after the point — else d1.d2…E<E>"
  [neg digs e]
  (let [k (count digs)
        body (cond
               (and (>= e 0) (< e 7))
                 (if (> k (+ e 1))
                   (str (subs digs 0 (+ e 1)) "." (subs digs (+ e 1)))
                   (str digs (apply str (repeat (- (+ e 1) k) "0")) ".0"))
               (and (< e 0) (>= e -3))
                 (str "0." (apply str (repeat (- (- 0 e) 1) "0")) digs)
               :else
                 (str (subs digs 0 1) "." (if (> k 1) (subs digs 1) "0") "E" e))]
    (if neg (str "-" body) body)))

(defn toString
  "Double.toString(d)"
  [d]
  (let [d (n/number-arg! d)]
    (cond (NaN? d) "NaN"
          (= d ##Inf) "Infinity"
          (= d ##-Inf) "-Infinity"
          (== d 0) (if (neg-zero? d) "-0.0" "0.0")
          :else (let [neg (< d 0)
                      a (if neg (- 0 d) d)
                      [digs e] (shortest-digits a)
                      [digs e] (if (and (= (count digs) 1) (< a 2.2250738585072014E-308)) (two-digit-subnormal a) [digs e])]
                  (layout neg digs e)))))

;; ── the JS numeric formatters: toFixed · toExponential · toPrecision ───────────────────────────────────
;; Number.prototype's three, the member surface (.toFixed x 6) the CLJS-flavoured corpus calls (the bddicken
;; bench formatter family): a java.lang.Double has no such JDK method, so the member refused — "No matching
;; method toFixed found taking 1 args for class java.lang.Double" (measured on main's builder, levenshtein
;; form 642). JS semantics, computed EXACTLY: a double's decimal expansion is finite, so each formatter is
;; string rounding over the exact digits — no f64 arithmetic past the decomposition, so (2.675).toFixed(2)
;; is "2.67" (the stored value is below 2.675) as JS answers, never the shortest-digits "2.68".

(defn- limbs-of
  "the 16-bit limbs (little-endian) of the integer-valued double m, 0 <= m < 2^53, as longs (unit N: a limb is
   printed by str, and (str 123.0) is \"123.0\")"
  [m]
  (loop [m (long m) acc []]
    (if (= m 0)
      (if (empty? acc) [0] acc)
      (let [q (quot m 65536)]
        (recur q (conj acc (- m (* q 65536))))))))

(defn- limbs-mul-small
  "limbs times a small positive integer k (< 2^21; every step exact in a long)"
  [limbs k]
  (loop [i 0 carry 0 acc []]
    (if (< i (count limbs))
      (let [t (+ (* (nth limbs i) k) carry)
            q (quot t 65536)]
        (recur (+ i 1) q (conj acc (- t (* q 65536)))))
      (if (> carry 0) (conj acc carry) acc))))

(defn- limbs-shl
  "limbs shifted left by `bits` bits"
  [limbs bits]
  (let [wl  (quot bits 16)
        b   (rem bits 16)
        pad (into (vec (repeat wl 0)) limbs)]
    (if (= b 0)
      pad
      (let [mul (bit-shift-left 1 b)]
        (loop [i 0 carry 0 acc []]
          (if (< i (count pad))
            (let [t (+ (* (nth pad i) mul) carry)
                  q (quot t 65536)]
              (recur (+ i 1) q (conj acc (- t (* q 65536)))))
            (if (> carry 0) (conj acc carry) acc)))))))

(defn- limbs-divmod-1e9
  "limbs (little-endian) divided by 10^9: [quotient-limbs remainder], an exact quot and rem over longs (the
   dividend per step is below 2^46; until unit N an f64 quotient, corrected once)"
  [limbs]
  (loop [i (- (count limbs) 1) r 0 q (vec limbs)]
    (if (< i 0)
      [q r]
      (let [cur (+ (* r 65536) (nth limbs i))
            d   (quot cur 1000000000)
            rr  (rem cur 1000000000)]
        (recur (- i 1) rr (assoc q i d))))))

(defn- limbs-trim [l] (if (and (> (count l) 1) (= (peek l) 0)) (recur (pop l)) l))

(defn- limbs->digits
  "the decimal digit string of the limbs' integer"
  [limbs]
  (loop [ls limbs groups []]
    (let [ls (limbs-trim ls)]
      (if (and (= (count ls) 1) (= (first ls) 0))
        (if (empty? groups) "0" (apply str groups))
        ;; the group this division leaves most-significant is padded only when a trimmed quotient remains:
        ;; the raw quotient keeps the input's limb count, so a value collapsing to [0 0] would otherwise
        ;; zero-pad the leading group (measured: 5.555.toFixed(2) read "0005.55")
        (let [[q r] (limbs-divmod-1e9 ls)
              q (limbs-trim q)
              g (str r)
              g (if (and (= (count q) 1) (= (first q) 0)) g
                    (str (apply str (repeat (- 9 (count g)) "0")) g))]
          (recur q (cons g groups)))))))

(defn- exact-decimal
  "[digits s] of a finite a > 0 with a = (digits read as an integer) * 10^-s: the EXACT expansion.
   a = m * 2^(e-52) with m its integer mantissa; past the point the 2^-s is m * 5^s over 10^s"
  [a]
  (if (== a 0)
    ["0" 0]
    (let [e  (binary-exponent a)
          m  (scale2 a (- 52 e))
          sh (- e 52)
          ls (limbs-of m)]
      (if (>= sh 0)
        [(limbs->digits (limbs-shl ls sh)) 0]
        (let [s  (- sh)
              ls (loop [l ls k s] (if (>= k 9) (recur (limbs-mul-small l 1953125) (- k 9)) l))
              ls (loop [l ls k (rem s 9)] (if (> k 0) (recur (limbs-mul-small l 5) (- k 1)) l))]
          [(limbs->digits ls) s])))))

(defn- digit-inc
  "a vector of digit values incremented as a decimal integer: [digits grew?]"
  [ds]
  (loop [i (- (count ds) 1) ds ds]
    (cond (< i 0) [(vec (cons 1 ds)) true]
          (< (nth ds i) 9) [(assoc ds i (+ (nth ds i) 1)) false]
          :else (recur (- i 1) (assoc ds i 0)))))

(defn- digits-str [dv] (apply str (map (fn [d] (char (+ 48 d))) dv)))

(defn- round-digits
  "the first `keep` (>= 1) digits of the exact digit string `digs`, rounded half up at the cut (the digit
   after the cut decides: >= 5 rounds up, a tie included — JS takes the larger n on a magnitude): [string
   grew?], the string exactly `keep` digits, zero-padded when digs runs out (exact zeros follow it)"
  [digs keep]
  (let [dv (mapv (fn [c] (- c 48)) (mapv int digs))
        l  (count dv)
        kept (vec (take keep (concat dv (repeat 0))))]
    (if (and (< keep l) (>= (nth dv keep) 5))
      (let [[ds grew] (digit-inc kept)] [(digits-str ds) grew])
      [(digits-str kept) false])))

(defn- fmt-fixed
  "the toFixed body of digit string R (the digits of round(a * 10^f)) at f fraction digits, signed"
  [neg r f]
  (str (if neg "-" "")
       (if (= f 0)
         r
         (let [r (str (apply str (repeat (max 0 (- (+ f 1) (count r))) "0")) r)
               k (- (count r) f)]
           (str (subs r 0 k) "." (subs r k))))))

(defn- digits-arg!
  "a formatter's digits argument as JS reads it (ToIntegerOrInfinity, then the range check)"
  [v lo hi who]
  (let [f (n/d2i (n/number-arg! v) -2147483648 2147483647)]
    (if (or (< f lo) (> f hi))
      (i/throw! "js.RangeError" (str who "() argument must be between " lo " and " hi))
      f)))

(defn- js-number-str
  "JS's ToString of a finite non-zero double (the shortest digits, JS's layout: fixed inside
   1e-6 <= |x| < 1e21, one-digit exponential outside) — the rendering toFixed's large-magnitude
   branch and a no-argument toPrecision answer with"
  [x]
  (let [neg (< x 0)
        a   (if neg (- 0 x) x)
        [digs e] (shortest-digits a)
        k   (count digs)
        np  (+ e 1)]
    (str (if neg "-" "")
         (cond (and (<= k np) (<= np 21)) (str digs (apply str (repeat (- np k) "0")))
               (and (< 0 np) (<= np 21)) (str (subs digs 0 np) "." (subs digs np))
               (and (< -6 np) (<= np 0)) (str "0." (apply str (repeat (- 0 np) "0")) digs)
               :else (str (subs digs 0 1) (if (> k 1) (str "." (subs digs 1)) "")
                          "e" (if (>= e 0) "+" "-") (if (>= e 0) e (- 0 e)))))))

(defn toFixed
  "Number.prototype.toFixed(f): exactly f digits after the point, the exact value rounded at the cut;
   |x| >= 1e21 is JS's ToString of x"
  [x f]
  (let [x (n/number-arg! x)
        f (digits-arg! f 0 100 "toFixed")]
    (cond (NaN? x) "NaN"
          (= x ##Inf) "Infinity"
          (= x ##-Inf) "-Infinity"
          :else (let [neg (< x 0)
                      a   (if neg (- 0 x) x)]
                  (if (>= a 1.0E21)
                    (js-number-str x)
                    (let [[digs s] (exact-decimal a)
                          shift (- f s)
                          r (cond (>= shift 0) (str digs (apply str (repeat shift "0")))
                                  :else (let [keep (- (count digs) (- shift))]
                                          (cond (>= keep 1) (first (round-digits digs keep))
                                                (= keep 0) (if (>= (- (int (first (mapv int digs))) 48) 5) "1" "0")
                                                :else "0")))]
                      (fmt-fixed neg r f)))))))

(defn toExponential
  "Number.prototype.toExponential(f): one digit, f fraction digits, e±X — rounded as toFixed rounds"
  ([x] (let [x (n/number-arg! x)]
         (cond (NaN? x) "NaN"
               (= x ##Inf) "Infinity"
               (= x ##-Inf) "-Infinity"
               (== x 0) "0e+0"
               :else (let [neg (< x 0)
                           a   (if neg (- 0 x) x)
                           [sd e] (shortest-digits a)]
                       (str (if neg "-" "") (subs sd 0 1)
                            (if (> (count sd) 1) (str "." (subs sd 1)) "")
                            "e" (if (>= e 0) "+" "-") (if (>= e 0) e (- 0 e)))))))
  ([x f]
   (let [x (n/number-arg! x)
         f (digits-arg! f 0 100 "toExponential")]
     (cond (NaN? x) "NaN"
           (= x ##Inf) "Infinity"
           (= x ##-Inf) "-Infinity"
           :else (let [neg (< x 0)
                       a   (if neg (- 0 x) x)
                       [digs s] (exact-decimal a)
                       e10 (- (count digs) s 1)
                       [rd grew] (round-digits digs (+ f 1))
                       e10 (if grew (+ e10 1) e10)
                       rd  (if grew (subs rd 0 (+ f 1)) rd)]
                   (str (if neg "-" "") (subs rd 0 1)
                        (if (> f 0) (str "." (subs rd 1)) "")
                        "e" (if (>= e10 0) "+" "-") (if (>= e10 0) e10 (- 0 e10))))))))

(defn toPrecision
  "Number.prototype.toPrecision(p): p significant digits — the exponential form when the decimal exponent
   is below -6 or reaches p, the fixed form inside; no argument is JS's ToString"
  ([x] (let [x (n/number-arg! x)]
         (cond (NaN? x) "NaN"
               (= x ##Inf) "Infinity"
               (= x ##-Inf) "-Infinity"
               (== x 0) "0"
               :else (js-number-str x))))
  ([x p]
   (let [x (n/number-arg! x)
         p (digits-arg! p 1 100 "toPrecision")]
     (cond (NaN? x) "NaN"
           (= x ##Inf) "Infinity"
           (= x ##-Inf) "-Infinity"
           :else (let [neg (< x 0)
                       a   (if neg (- 0 x) x)
                       [digs s] (exact-decimal a)
                       e10 (- (count digs) s 1)
                       [rd grew] (round-digits digs p)
                       e10 (if grew (+ e10 1) e10)
                       rd  (if grew (subs rd 0 p) rd)]
                   (str (if neg "-" "")
                        (if (or (< e10 -6) (>= e10 p))
                          (str (subs rd 0 1) (if (> p 1) (str "." (subs rd 1)) "")
                               "e" (if (>= e10 0) "+" "-") (if (>= e10 0) e10 (- 0 e10)))
                          (if (>= e10 0)
                            (let [ip (subs (str rd (apply str (repeat (- (+ e10 1) (count rd)) "0"))) 0 (+ e10 1))
                                  fr (subs rd (min (count rd) (+ e10 1)))]
                              (str ip (if (empty? fr) "" (str "." fr))))
                            (str "0." (apply str (repeat (- (- 0 e10) 1) "0")) rd)))))))))

;; ── Double.parseDouble ───────────────────────────────────────────────────────────────────────────────
(defn java-trim
  "String.trim: the chars <= U+0020 at either end removed"
  [s]
  (let [cps (mapv int s)
        n (count cps)
        a (loop [a 0] (if (and (< a n) (<= (nth cps a) 32)) (recur (+ a 1)) a))
        b (loop [b n] (if (and (> b a) (<= (nth cps (- b 1)) 32)) (recur (- b 1)) b))]
    (if (and (= a 0) (= b n)) s (apply str (map char (subvec cps a b))))))

(defn parse-hex
  "Java's hexadecimal significand: [+|-] 0x|0X hexdigits [. hexdigits] (or . hexdigits) p|P [+|-] digits
   [f|F|d|D], the value significand * 2^exponent; nil when `t` is not one"
  [t]
  (let [cps (mapv int t)
        n   (count cps)
        at  (fn [k] (if (< k n) (nth cps k) -1))
        neg (= (at 0) 45)
        k0  (if (or neg (= (at 0) 43)) 1 0)]
    (if (not (and (= (at k0) 48) (or (= (at (+ k0 1)) 120) (= (at (+ k0 1)) 88))))
      nil
      (let [[v k nd]  (loop [k (+ k0 2) v 0 nd 0]
                        (let [dg (n/digit-value (at k) 16)]
                          (if (and (>= dg 0) (< (at k) 128)) (recur (+ k 1) (+ (* v 16.0) dg) (+ nd 1)) [v k nd])))
            [v k nf]  (if (= (at k) 46)
                        (loop [k (+ k 1) v v nf 0]
                          (let [dg (n/digit-value (at k) 16)]
                            (if (and (>= dg 0) (< (at k) 128)) (recur (+ k 1) (+ (* v 16.0) dg) (+ nf 1)) [v k nf])))
                        [v k 0])]
        (if (or (= (+ nd nf) 0) (not (or (= (at k) 112) (= (at k) 80))))
          nil
          (let [k   (+ k 1)
                eng (= (at k) 45)
                k   (if (or eng (= (at k) 43)) (+ k 1) k)
                [ex k ne] (loop [k k ex 0 ne 0]
                            (let [c (at k)]
                              (if (and (>= c 48) (<= c 57)) (recur (+ k 1) (+ (* ex 10) (- c 48)) (+ ne 1)) [ex k ne])))
                c   (at k)
                k   (if (or (= c 102) (= c 70) (= c 100) (= c 68)) (+ k 1) k)]
            (if (or (= ne 0) (not= k n))
              nil
              (let [p   (- (if eng (- 0 ex) ex) (* 4 nf))
                    mag (if (== v 0) 0 (if (> p 2000) ##Inf (if (< p -2200) 0 (scale2 v p))))
                    mag (n/->double mag)]
                (if neg (if (== mag 0) -0.0 (n/->double (- 0 mag))) mag)))))))))

(defn parseDouble
  "Double.parseDouble(s): the JDK's floating-point grammar (whitespace trimmed, NaN, Infinity, an f / d
   suffix, hex significands); NullPointerException for nil, NumberFormatException otherwise"
  [s]
  (cond
    (nil? s) (i/throw! "java.lang.NullPointerException" "Cannot invoke \"String.trim()\" because \"in\" is null")
    (not (string? s)) (n/class-cast! s "java.lang.String")
    :else (let [v (parse-double s)]
            (if (nil? v)
              (let [t (java-trim s)]
                (if (= t "")
                  (n/nfe! "empty String")
                  (let [h (parse-hex t)] (if (nil? h) (n/nfe! (str "For input string: \"" t "\"")) (vs.core/rt-dbl h)))))
              (vs.core/rt-dbl v)))))

(defn valueOf
  "Double.valueOf(String) / (double)"
  [x]
  (if (number? x) (n/->double x) (parseDouble x)))

(defn compare-doubles
  "Double.compare: -1, 0 or 1, -0.0 below 0.0 and NaN above everything (equal to itself)"
  [a b]
  (cond (< a b) -1
        (> a b) 1
        :else (let [[ah al] (double-limbs a) [bh bl] (double-limbs b)]
                (cond (< ah bh) -1 (> ah bh) 1 (< al bl) -1 (> al bl) 1 :else 0))))

(defn compare [a b] (compare-doubles a b))

(defn hashCode
  "Double.hashCode(d): (int) (bits ^ (bits >>> 32)) of doubleToLongBits"
  [d]
  (let [[hi lo] (double-limbs (n/number-arg! d))] (unchecked-int (bit-xor hi lo))))

(defn sum [a b] (+ (double a) (double b)))
(defn max [a b] (cond (NaN? a) a (NaN? b) b (> a b) a (< a b) b (neg-zero? a) b :else a))
(defn min [a b] (cond (NaN? a) a (NaN? b) b (< a b) a (> a b) b (neg-zero? a) a :else b))

(defn equals?
  "Double.equals: equal bits (NaN equals NaN, 0.0 is not -0.0)"
  [a b]
  (and (number? b)
       (= (i/class-name-of b) "java.lang.Double")
       (= (double-limbs a) (double-limbs b))))

(i/register-class! "java.lang.Double"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn [x] (if (string? x) (parseDouble x) (n/->double (n/number-arg! x))))
   :methods {"doubleValue" (fn [this] (n/->double this))
             "floatValue"  (fn [this] (n/->double this))
             "longValue"   (fn [this] (n/d2i this -9223372036854775808 9223372036854775807))
             "intValue"    (fn [this] (n/d2i this -2147483648 2147483647))
             "shortValue"  (fn [this] (n/wrap-bits (n/d2i this -2147483648 2147483647) 16))
             "byteValue"   (fn [this] (n/wrap-bits (n/d2i this -2147483648 2147483647) 8))
             "isNaN"       (fn [this] (NaN? this))
             "isInfinite"  (fn [this] (isInfinite this))
             "compareTo"   (fn [this o] (compare-doubles this o))
             "equals"      (fn [this o] (equals? this o))
             "hashCode"    (fn [this] (hashCode this))
             "toString"    (fn [this] (toString this))
             ;; the JS Number formatters (Number.prototype): no JDK namesakes — the member surface the
             ;; corpus calls; toFixed() with no argument is JS's f = 0
             "toFixed"       (fn [this & ds] (toFixed this (if (empty? ds) 0 (first ds))))
             "toExponential" (fn [this & ds] (if (empty? ds) (toExponential this) (toExponential this (first ds))))
             "toPrecision"   (fn [this & ds] (if (empty? ds) (toPrecision this) (toPrecision this (first ds))))}})
