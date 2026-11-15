(ns pkt-a6a-math-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.lang.Math]
            [java.lang.StrictMath]))

;; UP1 packet A6a — java.lang.Math and java.lang.StrictMath (vs/src/java/lang/{Math,StrictMath}.vs) under the contract
;; test/up1-conformance/A6-CONTRACT.md, through the fully-qualified spellings the lowering turns Math/m into. Every
;; expected double is the JDK 21's (StrictMath / Math on this box); the transcendental ones are bit for bit (= on two
;; doubles is IEEE equality; -0.0 is checked by its sign, NaN by NaN?).

(defn thrown [f] (try [:returned (f)] (catch :default e [(i/class-name-of e) (ex-message e)])))
;; a signed zero by its reciprocal; `zero?`, not `(= x 0)`: a Double is never `=` to the Long 0 in a user namespace (UP1 A2)
(defn neg-zero? [x] (and (zero? x) (= (/ 1 x) ##-Inf)))
(defn pos-zero? [x] (and (zero? x) (= (/ 1 x) ##Inf)))

(deftest constants-and-class
  (is (= [2.718281828459045 3.141592653589793 6.283185307179586]
         [java.lang.Math/E java.lang.Math/PI java.lang.Math/TAU]))
  (is (= [2.718281828459045 3.141592653589793] [java.lang.StrictMath/E java.lang.StrictMath/PI]))
  (is (true? (i/known-class? "java.lang.Math")))
  (is (true? (i/known-class? "java.lang.StrictMath"))))

(deftest corpus-rows
  (testing "clojure.math :: Math statics behind the new clojure.math fns (the row's str of -1.0 is the printer's, A2)"
    (is (= [1.0 3 1.0000000000000002 0.9999999999999999 0.9999999999999999 2.220446049250313E-16 -1.0 3 12]
           [(java.lang.Math/IEEEremainder 10.0 3.0) (java.lang.Math/addExact 1 2) (java.lang.Math/nextUp 1.0)
            (java.lang.Math/nextDown 1.0) (java.lang.Math/nextAfter 1.0 0.0) (java.lang.Math/ulp 1.0)
            (java.lang.Math/copySign 1.0 -0.0) (java.lang.Math/negateExact -3) (java.lang.Math/multiplyExact 3 4)])))
  (testing "clojure.math :: Math/copySign, max, min and signum on -0.0 and NaN"
    (is (= -2.0 (java.lang.Math/copySign 2.0 -0.0)))
    (is (pos-zero? (java.lang.Math/max -0.0 0.0)))
    (is (neg-zero? (java.lang.Math/min -0.0 0.0)))
    (is (= [true true true] [(NaN? (java.lang.Math/max ##NaN 1.0)) (NaN? (java.lang.Math/min 1.0 ##NaN))
                             (NaN? (java.lang.Math/signum ##NaN))]))
    (is (neg-zero? (java.lang.Math/signum -0.0))))
  (testing "errors :: a Math static rejects a non-number"
    (is (= ["java.lang.ClassCastException"
            "class java.lang.String cannot be cast to class java.lang.Number (java.lang.String and java.lang.Number are in module java.base of loader 'bootstrap')"]
           (thrown #(java.lang.Math/sqrt "a"))))))

(deftest clojure-math-surface
  ;; the values A2's clojure.math rows read through Math (their own expectations)
  (is (= [0 1 -1 10 -1023 3 1024 1024 -1023 1023]
         (mapv (fn [x] (java.lang.Math/getExponent x)) [1.0 2.0 0.5 1024.5 0.0 -8.0 ##Inf ##NaN 4.9E-324 1.7976931348623157E308])))
  (is (= [1.0000000000000002 0.9999999999999999 4.9E-324 -4.9E-324 4.9E-324 1.0 ##Inf 1.7976931348623157E308]
         (mapv (fn [[a b]] (java.lang.Math/nextAfter a b))
               [[1.0 2.0] [1.0 0.0] [0.0 1.0] [0.0 -1.0] [-0.0 1.0] [1.0 1.0] [1.7976931348623157E308 ##Inf] [##Inf 0.0]])))
  (is (= [1.0000000000000002 -0.9999999999999999 4.9E-324 4.9E-324 ##Inf ##Inf -1.7976931348623157E308]
         (mapv (fn [x] (java.lang.Math/nextUp x)) [1.0 -1.0 0.0 -0.0 1.7976931348623157E308 ##Inf ##-Inf])))
  (is (= [0.9999999999999999 -1.0000000000000002 -4.9E-324 -4.9E-324 ##-Inf 1.7976931348623157E308]
         (mapv (fn [x] (java.lang.Math/nextDown x)) [1.0 -1.0 0.0 -0.0 ##-Inf ##Inf])))
  (is (= [2.220446049250313E-16 2.220446049250313E-16 4.9E-324 1.9073486328125E-6 1.99584030953472E292 4.9E-324 ##Inf ##Inf]
         (mapv (fn [x] (java.lang.Math/ulp x)) [1.0 -1.0 0.0 1.0E10 1.7976931348623157E308 4.9E-324 ##Inf ##-Inf])))
  (is (= [6.0 0.5 ##Inf 0.0 9.9E-324] (mapv (fn [[a n]] (java.lang.Math/scalb a n)) [[3.0 1] [1.0 -1] [1.0 1024] [1.0 -1075] [1.5 -1074]])))
  (is (neg-zero? (java.lang.Math/scalb -0.0 3)))
  (is (= [1.0 -1.0 1.0 -1.0 -1.0 3.0]
         (mapv (fn [[a b]] (java.lang.Math/IEEEremainder a b)) [[10.0 3.0] [11.0 3.0] [5.0 2.0] [7.0 2.0] [-5.0 2.0] [3.0 ##Inf]])))
  (is (= [true true true] [(NaN? (java.lang.Math/IEEEremainder 1.0 0.0)) (NaN? (java.lang.Math/IEEEremainder ##Inf 2.0))
                           (neg-zero? (java.lang.Math/IEEEremainder -4.0 2.0))]))
  (is (= [-1.0 1.0 -1.0 1.0 -3.0] (mapv (fn [[a b]] (java.lang.Math/copySign a b)) [[1.0 -2.0] [-1.0 2.0] [1.0 -0.0] [-1.0 0.0] [3 -1]])))
  (is (neg-zero? (java.lang.Math/copySign 0.0 -5.0)))
  (is (= [1024 0 3 2.0 -1.0] [(long (java.lang.Math/pow 2 10)) (long (java.lang.Math/tan 0)) (java.lang.Math/round 2.6)
                              (java.lang.Math/floor 2.9) (java.lang.Math/signum -7.2)]))
  (is (= 5 (long (java.lang.Math/hypot 3 4))))
  (is (< 3.14 (java.lang.Math/toRadians 180) 3.15)))

(deftest exact-family
  (let [mx 9223372036854775807 mn -9223372036854775808 ov ["java.lang.ArithmeticException" "long overflow"]]
    (is (= [7 ov ov] [(java.lang.Math/addExact 3 4) (thrown #(java.lang.Math/addExact mx 1)) (thrown #(java.lang.Math/addExact mn -1))]))
    (is (= [-1 ov] [(java.lang.Math/subtractExact 3 4) (thrown #(java.lang.Math/subtractExact mn 1))]))
    (is (= [42 -9223372036854775808 ov ov]
           [(java.lang.Math/multiplyExact 6 7) (java.lang.Math/multiplyExact -4294967296 2147483648)
            (thrown #(java.lang.Math/multiplyExact 4294967296 4294967296)) (thrown #(java.lang.Math/multiplyExact mn -1))]))
    (is (= [2 0 -5 ov ov ov]
           [(java.lang.Math/incrementExact 1) (java.lang.Math/decrementExact 1) (java.lang.Math/negateExact 5)
            (thrown #(java.lang.Math/incrementExact mx)) (thrown #(java.lang.Math/decrementExact mn)) (thrown #(java.lang.Math/negateExact mn))]))
    (is (= [7 ["java.lang.ArithmeticException" "integer overflow"]]
           [(java.lang.Math/toIntExact 7) (thrown #(java.lang.Math/toIntExact 3000000000))]))
    (is (= ["java.lang.ArithmeticException" "Overflow to represent absolute value of Long.MIN_VALUE"]
           (thrown #(java.lang.Math/absExact mn)))))
  (is (= [-4 1 4 -1 -1 3] [(java.lang.Math/floorDiv -7 2) (java.lang.Math/floorMod -7 2) (java.lang.Math/ceilDiv 7 2)
                           (java.lang.Math/ceilMod 7 2) (java.lang.Math/floorMod 7 -2) (java.lang.Math/floorDiv 7 2)]))
  (is (= ["java.lang.ArithmeticException" "/ by zero"] (thrown #(java.lang.Math/floorDiv 1 0))))
  (is (= [1 -1897353801850] [(java.lang.Math/multiplyHigh 9223372036854775807 3)
                             (java.lang.Math/multiplyHigh -5000000000000000 7000000000000000)])))

(deftest overloads-and-arguments
  (testing "a long stays a long, a double a double"
    (is (= [3 2.5 -9223372036854775808] [(java.lang.Math/abs -3) (java.lang.Math/abs -2.5) (java.lang.Math/abs -9223372036854775808)]))
    (is (pos-zero? (java.lang.Math/abs -0.0)))
    (is (= [2 2.5 1 -0.5] [(java.lang.Math/max 1 2) (java.lang.Math/max 1 2.5) (java.lang.Math/min 1 2) (java.lang.Math/min -0.5 2)]))
    (is (= [true true true] [(double? (java.lang.Math/floor 2.5)) (double? (java.lang.Math/sqrt 4)) (integer? (java.lang.Math/round 2.5))]))
    (is (= [3 1 2] [(java.lang.Math/clamp 5 1 3) (java.lang.Math/clamp -5 1 3) (java.lang.Math/clamp 2 1 3)])))
  (testing "the reflector's refusals and the JVM's casts"
    (is (= ["java.lang.IllegalArgumentException" "No matching method abs found taking 1 args"] (thrown #(java.lang.Math/abs "a"))))
    (is (= ["java.lang.IllegalArgumentException" "No matching method max found taking 2 args"] (thrown #(java.lang.Math/max nil 1))))
    (is (= ["java.lang.IllegalArgumentException" "No matching method addExact found taking 2 args"] (thrown #(java.lang.Math/addExact 1.5 2))))
    (is (= ["java.lang.NullPointerException" "Cannot invoke \"java.lang.Number.doubleValue()\" because \"x\" is null"]
           (thrown #(java.lang.Math/sqrt nil))))
    (is (= "java.lang.ClassCastException" (first (thrown #(java.lang.Math/pow :a 2)))))
    (is (= ["java.lang.IllegalArgumentException" "3 > 1"] (thrown #(java.lang.Math/clamp 2 3 1))))))

(deftest rounding
  (is (= [3 -2 0 0 0 9223372036854775807 -9223372036854775808]
         [(java.lang.Math/round 2.5) (java.lang.Math/round -2.5) (java.lang.Math/round 0.49999999999999994) (java.lang.Math/round -0.5)
          (java.lang.Math/round ##NaN) (java.lang.Math/round 1.0E300) (java.lang.Math/round ##-Inf)]))
  (is (= [2.0 -2.0 4.0 -1.0 2.0 3.0] [(java.lang.Math/rint 2.5) (java.lang.Math/rint -2.5) (java.lang.Math/rint 3.5)
                                      (java.lang.Math/floor -0.5) (java.lang.Math/floor 2.9) (java.lang.Math/ceil 2.1)]))
  (is (= [true true true] [(neg-zero? (java.lang.Math/ceil -0.5)) (neg-zero? (java.lang.Math/rint -0.4)) (neg-zero? (java.lang.Math/floor -0.0))])))

(deftest strict-bits
  (testing "sqrt is correctly rounded (a binade's edge, a subnormal)"
    (is (= [1.9999999999999998 1.4142135623730951 9.999999999999986E-156]
           [(java.lang.StrictMath/sqrt 3.9999999999999996) (java.lang.StrictMath/sqrt 2.0) (java.lang.StrictMath/sqrt 1.0E-310)])))
  (testing "trigonometric, the huge arguments through k_rem_pio2"
    (is (= [-0.8522008497671888 -0.5753861119575491 1.633123935319537E16 -0.9899924966004454 0.7470222972386603 -0.34999350217129294]
           [(java.lang.StrictMath/sin 1.0E22) (java.lang.StrictMath/cos 1.0E300) (java.lang.StrictMath/tan 1.5707963267948966)
            (java.lang.StrictMath/cos 3.0) (java.lang.StrictMath/tan -2.5) (java.lang.StrictMath/sin 1000000.0)]))
    (is (neg-zero? (java.lang.StrictMath/sin -0.0)))
    (is (= [0.5235987755982989 1.4292568534704693 2.34619382340565 0.9272952180016123 1.2490457723982544 -2.677945044588987 3.141592653589793]
           [(java.lang.StrictMath/asin 0.5) (java.lang.StrictMath/asin 0.99) (java.lang.StrictMath/acos -0.7) (java.lang.StrictMath/acos 0.6)
            (java.lang.StrictMath/atan 3.0) (java.lang.StrictMath/atan2 -1.0 -2.0) (java.lang.StrictMath/atan2 1.0E-310 -1.0)])))
  (testing "exponential and logarithms"
    (is (= [1.6549840276802644E308 4.9E-324 0.22313016014842982 1.3498588075760032 -744.4400719213812 2.302585092994046 3.0 0.3010299956639812]
           [(java.lang.StrictMath/exp 709.7) (java.lang.StrictMath/exp -745.0) (java.lang.StrictMath/exp -1.5) (java.lang.StrictMath/exp 0.3)
            (java.lang.StrictMath/log 4.9E-324) (java.lang.StrictMath/log 10.0) (java.lang.StrictMath/log10 1000.0) (java.lang.StrictMath/log10 2.0)]))
    (is (= [9.999999999500001E-11 -0.6931471805599453 1.3862943611198906 1.00000000005E-10 -0.2591817793182821 6.38905609893065 5.184705528587072E21]
           [(java.lang.StrictMath/log1p 1.0E-10) (java.lang.StrictMath/log1p -0.5) (java.lang.StrictMath/log1p 3.0) (java.lang.StrictMath/expm1 1.0E-10)
            (java.lang.StrictMath/expm1 -0.3) (java.lang.StrictMath/expm1 2.0) (java.lang.StrictMath/expm1 50.0)])))
  (testing "hyperbolic, cube root, hypot"
    (is (= [0.5210953054937474 -5.343237290762231E12 1.0050041680558035 1.1169973830808557E308 0.46211715726000974 -0.9950547536867305]
           [(java.lang.StrictMath/sinh 0.5) (java.lang.StrictMath/sinh -30.0) (java.lang.StrictMath/cosh 0.1) (java.lang.StrictMath/cosh 710.0)
            (java.lang.StrictMath/tanh 0.5) (java.lang.StrictMath/tanh -3.0)]))
    (is (= [1.2599210498948732 -4.641588833612774E-104 1.4142135623730952E300 3.162E-320]
           [(java.lang.StrictMath/cbrt 2.0) (java.lang.StrictMath/cbrt -1.0E-310) (java.lang.StrictMath/hypot 1.0E300 1.0E300)
            (java.lang.StrictMath/hypot 1.0E-320 3.0E-320)])))
  (testing "pow"
    (is (= [1024.0 -8.0 0.0 2.6881038582144647E43 3.162277660168379E-6 ##-Inf 29.67413253642086]
           [(java.lang.StrictMath/pow 2.0 10.0) (java.lang.StrictMath/pow -2.0 3.0) (java.lang.StrictMath/pow 0.5 1075.0)
            (java.lang.StrictMath/pow 1.0000001 1.0E9) (java.lang.StrictMath/pow 10.0 -5.5) (java.lang.StrictMath/pow -0.0 -3.0)
            (java.lang.StrictMath/pow 2.5 3.7)]))
    (is (NaN? (java.lang.StrictMath/pow -8.0 (/ 1.0 3)))))
  (testing "Math answers what StrictMath answers"
    (is (= [(java.lang.StrictMath/sin 2.0) (java.lang.StrictMath/exp 2.0) (java.lang.StrictMath/pow 3.0 0.7)]
           [(java.lang.Math/sin 2.0) (java.lang.Math/exp 2.0) (java.lang.Math/pow 3.0 0.7)]))))

(deftest random
  (let [rs (mapv (fn [_] (java.lang.Math/random)) (range 50))]
    (is (every? (fn [r] (and (double? r) (<= 0.0 r) (< r 1.0))) rs))
    (is (< 1 (count (set rs))))
    (is (double? (java.lang.StrictMath/random)))))
