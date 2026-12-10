(ns js.Number
  "js.Number — JavaScript's Number and Number.prototype (CLJSJ; docs/cljs-compat/design.md §5). A number here is a
   double, as JavaScript's, and prints as JavaScript prints it; toFixed / toPrecision / toString(radix) format it
   in .vs. Numbers are worked as doubles here (a long argument is made one) and printed through j/to-str."
  {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- arg [args k] (nth args k nil))

(defn- digits-of
  "the decimal digits of the non-negative integer n (a double that holds an integer), as a string"
  [n]
  (if (< n 1)
    "0"
    (loop [n (double n) acc ()]
      (if (< n 1)
        (apply str acc)
        (let [q (j/js-floor (/ n 10)) d (int (- n (* q 10)))]
          (recur q (cons (subs "0123456789" d (inc d)) acc)))))))

(defn to-fixed
  "Number.prototype.toFixed: x rounded half away from zero to `k` decimals (0..100)"
  [x k]
  (cond (j/nan? x) "NaN"
        (= x j/infinity) "Infinity"
        (= x (- 0 j/infinity)) "-Infinity"
        (>= (if (< x 0) (- 0 x) x) 1e21) (j/to-str x)
        :else
        (let [neg? (< x 0)
              ax (if neg? (- 0 x) x)
              scale (loop [s 1.0 i 0] (if (< i k) (recur (* s 10) (inc i)) s))
              n (j/js-floor (+ (* ax scale) 0.5))
              ds (digits-of n)
              ds (if (<= (count ds) k) (str (apply str (repeat (- (inc k) (count ds)) "0")) ds) ds)
              ip (subs ds 0 (- (count ds) k))
              fp (subs ds (- (count ds) k))
              body (if (= k 0) ip (str ip "." fp))]
          (if (and neg? (> n 0)) (str "-" body) body))))

(defn to-radix
  "Number.prototype.toString(radix) of an integer (a fraction keeps base 10 — recorded)"
  [x radix]
  (if (or (nil? radix) (== radix 10) (not (== x (j/js-floor x))))
    (j/to-str x)
    (let [neg? (< x 0) n (double (if neg? (- 0 x) x))
          s (if (= n 0) "0"
                (loop [n n acc ()]
                  (if (< n 1) (apply str acc)
                      (let [q (j/js-floor (/ n radix)) d (int (- n (* q radix)))]
                        (recur q (cons (subs "0123456789abcdefghijklmnopqrstuvwxyz" d (inc d)) acc))))))]
      (if neg? (str "-" s) s))))

(defn to-precision
  "Number.prototype.toPrecision: `p` significant digits (fixed notation; an exponent form is not produced — recorded)"
  [x p]
  (if (or (nil? p) (j/nan? x) (== x 0)) (j/to-str x)
      (let [ax (double (if (< x 0) (- 0 x) x))
            mag (loop [m 0 v ax] (cond (>= v 10) (recur (inc m) (/ v 10)) (< v 1) (recur (dec m) (* v 10)) :else m))
            k (max 0 (- (dec (int p)) mag))]
        (to-fixed x k))))

(def proto-methods
  {"toFixed" (fn [x & a] (to-fixed x (let [k (arg a 0)] (if (nil? k) 0 (int k)))))
   "toString" (fn [x & a] (to-radix x (arg a 0)))
   "toPrecision" (fn [x & a] (to-precision x (arg a 0)))
   "toLocaleString" (fn [x & _] (j/to-str x))
   "valueOf" (fn [x] x)})

(j/register-class! "js.Number" {:super "js.Object" :methods proto-methods})
(j/register-class! "js.Boolean" {:super "js.Object" :methods {"toString" (fn [b] (if b "true" "false")) "valueOf" (fn [b] b)}})

(defn integer-value? [x] (and (number? x) (not (j/nan? x)) (not (= x j/infinity)) (not (= x (- 0 j/infinity))) (== x (j/js-floor x))))

(def ctor
  (j/register-global! "Number"
    (j/make-ctor "js.Number"
                 (fn [& a] (if (empty? a) 0 (j/to-number (arg a 0))))
                 (fn [& a] (if (empty? a) 0 (j/to-number (arg a 0))))
                 [["isInteger" (fn [& a] (integer-value? (arg a 0)))]
                  ["isSafeInteger" (fn [& a] (let [x (arg a 0)] (and (integer-value? x) (<= (if (< x 0) (- 0 x) x) 9007199254740991))))]
                  ["isFinite" (fn [& a] (let [x (arg a 0)] (and (number? x) (not (j/nan? x)) (not (= x j/infinity)) (not (= x (- 0 j/infinity))))))]
                  ["isNaN" (fn [& a] (j/nan? (arg a 0)))]
                  ["parseFloat" (fn [& a] (j/parse-float (arg a 0)))]
                  ["parseInt" (fn [& a] (j/parse-int (arg a 0) (arg a 1)))]
                  ["MAX_SAFE_INTEGER" 9007199254740991]
                  ["MIN_SAFE_INTEGER" -9007199254740991]
                  ["EPSILON" 2.220446049250313e-16]
                  ["MAX_VALUE" 1.7976931348623157e308]
                  ["MIN_VALUE" 5e-324]
                  ["POSITIVE_INFINITY" j/infinity]
                  ["NEGATIVE_INFINITY" (- 0 j/infinity)]
                  ["NaN" j/nan-value]])))

(j/register-global! "Boolean"
  (j/make-ctor "js.Boolean" (fn [& a] (j/js-truthy? (arg a 0))) (fn [& a] (j/js-truthy? (arg a 0))) []))
