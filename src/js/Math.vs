(ns js.Math
  "js.Math — JavaScript's Math (CLJSJ; docs/cljs-compat/design.md §5). An argument is read as JavaScript reads it
   (ToNumber: a string, a boolean, null); the transcendental functions are java.lang.StrictMath's fdlibm port (UP1
   A6a, bit for bit with the JDK — JavaScript engines answer within an ulp of it); floor, ceil, round, trunc, sign,
   abs, min, max, clz32, imul and fround's identity are computed here. Math.random is Park-Miller's minimal standard
   generator seeded from the clock." {:vs/lang true}
  (:require [vs.cljs :as j]
            [java.lang.StrictMath :as sm]))

(defn- n [x] (j/to-number x))
(defn- arg [args k] (nth args k nil))
(defn- bad? [x] (or (j/nan? x) (= x j/infinity) (= x (- 0 j/infinity))))

(defn floor [x] (j/js-floor (n x)))
(defn ceil [x] (let [v (n x)] (if (bad? v) v (- 0 (j/js-floor (- 0 v))))))
(defn trunc [x] (let [v (n x)] (if (bad? v) v (quot v 1))))
(defn round [x] (let [v (n x)] (if (bad? v) v (j/js-floor (+ v 0.5)))))
(defn sign [x] (let [v (n x)] (cond (j/nan? v) v (> v 0) 1 (< v 0) -1 :else v)))
(defn abs [x] (let [v (n x)] (if (< v 0) (- 0 v) v)))

(defn max* [xs]
  (loop [xs xs best (- 0 j/infinity)]
    (if (empty? xs) best (let [v (n (first xs))] (if (j/nan? v) v (recur (rest xs) (if (> v best) v best)))))))
(defn min* [xs]
  (loop [xs xs best j/infinity]
    (if (empty? xs) best (let [v (n (first xs))] (if (j/nan? v) v (recur (rest xs) (if (< v best) v best)))))))

(defn- unary [f] (fn [& a] (f (n (arg a 0)))))

(defn clz32 [x]
  (let [v (n x) u (if (bad? v) 0 (let [t (rem (quot v 1) 4294967296)] (if (< t 0) (+ t 4294967296) t)))]
    (if (= u 0) 32 (loop [k 0 b 2147483648] (if (>= u b) k (recur (inc k) (quot b 2)))))))

(defn- int32
  "JavaScript's ToInt32 of the number v: truncated, modulo 2^32, as a signed 32-bit long"
  [v]
  (if (bad? v)
    0
    (let [t (long (quot (rem v 4294967296) 1))
          u (if (< t 0) (+ t 4294967296) t)]
      (if (>= u 2147483648) (- u 4294967296) u))))

(defn imul [a b] (unchecked-multiply-int (int32 (n a)) (int32 (n b))))

;; Park-Miller's minimal standard generator: seed' = seed * 48271 mod (2^31 - 1), exact in doubles
(def -seed (atom nil))
(defn random []
  (let [s (deref -seed)
        s (if (nil? s) (+ 1 (long (rem (j/now-ms) 2147483646))) s)
        s2 (rem (* s 48271) 2147483647)]
    (reset! -seed s2)
    (/ (double (- s2 1)) 2147483646)))

(def math
  (j/register-global! "Math"
    (j/make-box "js.Math"
      [["E" 2.718281828459045] ["PI" 3.141592653589793] ["LN2" 0.6931471805599453] ["LN10" 2.302585092994046]
       ["LOG2E" 1.4426950408889634] ["LOG10E" 0.4342944819032518] ["SQRT2" 1.4142135623730951]
       ["SQRT1_2" 0.7071067811865476]
       ["floor" (fn [& a] (floor (arg a 0)))] ["ceil" (fn [& a] (ceil (arg a 0)))]
       ["round" (fn [& a] (round (arg a 0)))] ["trunc" (fn [& a] (trunc (arg a 0)))]
       ["sign" (fn [& a] (sign (arg a 0)))] ["abs" (fn [& a] (abs (arg a 0)))]
       ["max" (fn [& a] (max* a))] ["min" (fn [& a] (min* a))]
       ["sqrt" (unary sm/sqrt)] ["cbrt" (unary sm/cbrt)] ["exp" (unary sm/exp)] ["expm1" (unary sm/expm1)]
       ["log" (unary sm/log)] ["log10" (unary sm/log10)] ["log1p" (unary sm/log1p)]
       ["log2" (fn [& a] (/ (sm/log (n (arg a 0))) 0.6931471805599453))]
       ["sin" (unary sm/sin)] ["cos" (unary sm/cos)] ["tan" (unary sm/tan)]
       ["asin" (unary sm/asin)] ["acos" (unary sm/acos)] ["atan" (unary sm/atan)]
       ["sinh" (unary sm/sinh)] ["cosh" (unary sm/cosh)] ["tanh" (unary sm/tanh)]
       ["atan2" (fn [& a] (sm/atan2 (n (arg a 0)) (n (arg a 1))))]
       ["pow" (fn [& a] (sm/pow (n (arg a 0)) (n (arg a 1))))]
       ["hypot" (fn [& a] (sm/sqrt (reduce (fn [acc x] (let [v (double (n x))] (+ acc (* v v)))) 0.0 a)))]
       ["random" (fn [& _] (random))]
       ["clz32" (fn [& a] (clz32 (arg a 0)))] ["imul" (fn [& a] (imul (arg a 0) (arg a 1)))]
       ["fround" (fn [& a] (n (arg a 0)))]])))
