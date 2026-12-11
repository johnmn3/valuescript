(ns pkt-a2-numbers-test
  "UP1 A2 — the full numeric tower (2026-10-04: ratios, bigints, BigDecimals, `=` across kinds,
   division-by-zero and type errors per Clojure; clojure.math as Clojure's). Slice 1, the literals: `1/2`, `1N` and
   `0.5M` compile to values of their own classes (the reader's 'rato' / 'bign' / 'bdec' blocks, program-runtime.wat
   $xkind), print as Clojure prints them, are `=` by category and value (a bigint to a long of the same value, a
   bigdec to a bigdec of the same value at any scale) and hash as `=` reads them. Before slice 1, `1/2` and `0.5M`
   did not compile (`vs-analyze: unported form ?`), `(= 1N 1N)` was false and `(pr-str 1N)` printed 1."
  (:require [clojure.test :refer [deftest is testing]]))
;; Slice 2, the classes: a float literal is a java.lang.Double whatever its value and an integer literal a Long, past
;; 2^53 too (program-runtime.wat $nkind / $mk_dbl / $mk_lng; analyzer.vs num-literal-node routes a user namespace's
;; literals and class predicates). Before slice 2: (str 1.0) "1", (integer? 1.0) true, (class 1.0) java.lang.Long,
;; (str 9223372036854775807) "9223372036854776000", (double 3) tripped.

(deftest exact-literals-are-values
  (testing "a ratio literal"
    (is (= 1/2 1/2))
    (is (not (= 1/2 1/3)))
    (is (= -1/2 -1/2))
    (is (ratio? 1/2))
    (is (not (ratio? 1)))
    (is (rational? 1/2))
    (is (number? 1/2))
    (is (not (integer? 1/2)))
    (is (not (float? 1/2)))
    (is (= "1/2" (str 1/2)))
    (is (= "1/2" (pr-str 1/2)))
    (is (= "-3/4" (pr-str -3/4))))
  (testing "a bigint literal"
    (is (= 1N 1N))
    (is (= 42N 42N))
    (is (not (= 1N 2N)))
    (is (= 1 1N))
    (is (= 1N 1))
    (is (= 18446744073709551616N 18446744073709551616N))
    (is (integer? 1N))
    (is (not (int? 1N)))
    (is (number? 1N))
    (is (= "42N" (pr-str 42N)))
    (is (= "42" (str 42N)))
    (is (= "0N" (pr-str 0N))))
  (testing "a bigdec literal"
    (is (= 0.5M 0.5M))
    (is (= 1.5M 1.50M))
    (is (= 0.0M 0M))
    (is (not (= 1.5M 1.6M)))
    (is (decimal? 1.5M))
    (is (not (decimal? 1.5)))
    (is (rational? 1.5M))
    (is (number? 1.5M))
    (is (= "1.5M" (pr-str 1.5M)))
    (is (= "1.50" (str 1.50M)))
    (is (= "0.0M" (pr-str 0.0M)))
    (is (= "1E-7M" (pr-str 0.0000001M)))
    (is (= "-2.5M" (pr-str -2.5M))))
  (testing "across classes"
    (is (not (= 1/2 0.5M)))
    (is (not (= 1N 1M)))
    (is (not (= 1/2 1)))))

(deftest exact-literals-hash-as-they-compare
  (is (= (hash 5N) (hash 5)))
  (is (= (hash 1/2) (hash 1/2)))
  (is (= (hash 1.5M) (hash 1.50M)))
  (is (= 2 (count (set [1/2 1/3 1/2]))))
  (is (= :x (get {1/2 :x} 1/2))))

(deftest quoted-exact-literals
  (is (= [1/2 2N 0.5M] '[1/2 2N 0.5M]))
  (is (= "[1/2 2N 0.5M]" (pr-str '[1/2 2N 0.5M]))))

(deftest doubles-and-longs-are-their-classes
  (testing "a float literal is a Double whatever its value"
    (is (float? 1.0))
    (is (double? 1.0))
    (is (not (integer? 1.0)))
    (is (not (int? 1.0)))
    (is (rational? 1))
    (is (not (rational? 1.5)))
    (is (= "1.0" (str 1.0)))
    (is (= "1.0" (pr-str 1.0)))
    (is (= "1.5" (str 1.5)))
    (is (= "-0.0" (str -0.0)))
    (is (= "1234567.0" (str 1234567.0)))
    (is (= "1.2345678E7" (str 12345678.0)))
    (is (= "1.0E-4" (str 0.0001)))
    (is (= "0.001" (str 0.001)))
    (is (= "2.3E-4" (str 2.3e-4)))
    (is (= "1.0E100" (str 1.0E100)))
    (is (= "1000.0" (str 1e3)))
    (is (= "##Inf" (pr-str ##Inf)))
    (is (= "Infinity" (str ##Inf)))
    (is (= "##NaN" (pr-str ##NaN)))
    (is (= "[##-Inf 1.0]" (str [##-Inf 1.0])))
    ;; JDK 19+: a subnormal prints the two digits nearest it when its shortest is one digit
    (is (= ["4.9E-324" "9.9E-324" "1.5E-323" "2.0E-323" "9.9E-323" "2.5E-322" "-4.9E-324" "2.2250738585072014E-308" "1.0E-310"]
           (mapv str [4.9E-324 9.9E-324 1.5E-323 2.0E-323 1.0E-322 2.5E-322 -4.9E-324 2.2250738585072014E-308 1.0E-310]))))
  (testing "an integer literal is a Long, past 2^53 too"
    (is (int? 3000000000))
    (is (integer? 9223372036854775807))
    (is (not (float? 9223372036854775807)))
    (is (= "9223372036854775807" (str 9223372036854775807)))
    (is (= "-9223372036854775808" (pr-str -9223372036854775808)))
    (is (= "9223372036854775807" (str Long/MAX_VALUE)))
    (is (= "-9223372036854775808" (str Long/MIN_VALUE)))
    (is (int? 0xFFFFFFFF))
    (is (= "4294967295" (str 0xFFFFFFFF)))
    (is (= "9223372036854775807" (str 0x7FFFFFFFFFFFFFFF)))
    (is (= "1099511627775" (str 2r1111111111111111111111111111111111111111)))
    (is (= 34 042))
    (is (= -34 -042))
    (is (= 0 00))
    (is (= "4294967295" (str 037777777777))))
  (testing "past a long an integer literal is a BigInt"
    (is (= "12345678901234567890N" (pr-str 12345678901234567890)))
    (is (= "12345678901234567890" (str 12345678901234567890))))
  (testing "the class"
    (is (= java.lang.Double (class 1.0)))
    (is (= java.lang.Long (class 1)))
    (is (= java.lang.Long (class 9223372036854775807))))
  (testing "the casts and the readers make Doubles"
    (is (= "3.0" (str (double 3))))
    (is (= "3.0" (str (float 3))))
    (is (= "4.0" (str (parse-double "4"))))
    (is (float? (read-string "1.0")))
    (is (= "1.0" (pr-str (read-string "1.0"))))
    (is (= "[1.0 18446744073709551616N]" (pr-str (read-string "[1.0 18446744073709551616]"))))
    (is (= 5 (num 5)))
    (is (= "9223372036854775807" (str (parse-long "9223372036854775807"))))
    (is (int? (parse-long "9223372036854775807")))
    (is (= "-9223372036854775808" (str (parse-long "-9223372036854775808"))))))

(deftest numbers-in-collection-keys
  (is (= :a (get {[1.5] :a} [1.5])))
  (is (= :a (get {[1.5] :a} [(+ 1.0 0.5)])))
  (is (= :b (get {{:x 1.5} :b} {:x (+ 1.0 0.5)})))
  (is (= 1 (count (set [[0.5] [0.5]]))))
  (is (= :b (get {[1/2 2N] :b} [1/2 2N])))
  (is (= :c (get {[9223372036854775807] :c} [9223372036854775807]))))

;; Slice 3, the arithmetic: a user namespace's + - * / … run over the tower (program-runtime.wat n_arith / n_div / n_qr,
;; analyzer.vs num-arith-name): the operands' categories combine (a Double over all; BigDecimal over Ratio over BigInt
;; over Long), a Long's runs exactly in i64 and overflows as Clojure's does, the exact categories exactly. Before slice
;; 3: (+ 1.5 1.5) printed 3, (/ 1 2) was 0.5, (/ 1 0) Infinity, (+ 1 "a") 2, (+ 1.5M 2.5M) trapped.
(deftest arithmetic-keeps-the-class
  (testing "Long and Double contagion"
    (is (= "3" (str (+ 1 2))))
    (is (= "3.0" (str (+ 1.5 1.5))))
    (is (= "6.0" (str (* 2.0 3))))
    (is (= "0.0" (str (- 0.5 0.5))))
    (is (= "2.5" (str (inc 1.5))))
    (is (= "6" (str (+ 1 2 3))))
    (is (= "7" (str (- 10 1 2))))
    (is (= "6.0" (str (* 1.5 2 2)))))
  (testing "division: a Long, a Ratio, a Double"
    (is (= "1/2" (pr-str (/ 1 2))))
    (is (= "2" (pr-str (/ 4 2))))
    (is (= "10" (pr-str (/ 60 2 3))))
    (is (= "-3/4" (pr-str (/ 3 -4))))
    (is (= "0.25" (str (/ 1.0 4))))
    (is (= "1/2" (pr-str (/ 2))))
    (is (= "##Inf" (pr-str (/ 1.0 0))))
    (is (= "1" (str (+ 1/2 1/2))))
    (is (= "5/6" (pr-str (+ 1/2 1/3))))
    (is (= "1/6" (pr-str (* 1/2 1/3))))
    (is (= "0.75" (str (+ 1/2 0.25)))))
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): + - * inc dec
  ;; and unary minus on longs wrap, the wasm instruction's answer; a program compiled with --long-overflow throw throws
  ;; the JVM's "long overflow". Before: "integer overflow" in every program
  (testing "a long past its range"
    (let [d1 (fn [wrapped] (if (= :throw (vs.core/long-overflow-mode)) "long overflow" wrapped))]
      (is (= (d1 -9223372036854775808) (try (+ Long/MAX_VALUE 1) (catch ArithmeticException e (.getMessage e)))))
      (is (= (d1 -9223372036709301616) (try (* 3037000500 3037000500) (catch ArithmeticException e (.getMessage e)))))
      (is (= (d1 -9223372036854775808) (try (inc Long/MAX_VALUE) (catch ArithmeticException e (.getMessage e)))))
      (is (= (d1 -9223372036854775808) (try (- Long/MIN_VALUE) (catch ArithmeticException e (.getMessage e))))))
    (is (= "9223372036854775808N" (pr-str (+' Long/MAX_VALUE 1))))
    (is (= "9223372036854775808N" (pr-str (inc' Long/MAX_VALUE))))
    (is (= "85070591730234615847396907784232501249N" (pr-str (*' Long/MAX_VALUE Long/MAX_VALUE))))
    (is (= "-9223372036854775808" (str (unchecked-add Long/MAX_VALUE 1))))
    (is (= "-2" (str (unchecked-multiply Long/MAX_VALUE 2))))
    (is (= "9223372036854775806" (str (- Long/MAX_VALUE 1))))
    (is (= "3" (str (+' 1 2)))))
  (testing "BigInt and BigDecimal"
    (is (= "3N" (pr-str (+ 1N 2))))
    (is (= "4.0M" (pr-str (+ 1.5M 2.5M))))
    (is (= "3.0000" (str (* 1.50M 2.00M))))
    (is (= "3.5M" (pr-str (- 5M 1.5M))))
    (is (= "-1.5M" (pr-str (- 1.5M))))
    (is (= "3.5M" (pr-str (+ 1.5M 2))))
    (is (= "3.5" (str (+ 1.5M 2.0))))
    (is (= "0.25M" (pr-str (/ 1M 4M))))
    (is (= "5M" (pr-str (/ 10M 2M))))
    (is (= "3.0M" (pr-str (/ 6.0M 2M))))
    (is (= "3E+1M" (pr-str (/ 6M 0.2M))))
    (is (= :nonterm (try (/ 1M 3M) (catch ArithmeticException _ :nonterm))))
    (is (= "4.0M" (pr-str (reduce + [1.5M 2.5M]))))
    (is (= "2.5M" (pr-str (inc 1.5M))))))

(deftest quot-rem-mod-max-min-abs
  (is (= ["-3" "-1" "1"] [(str (quot -7 2)) (str (rem -7 2)) (str (mod -7 2))]))
  (is (= ["3.0" "1.5" "0.5"] [(str (quot 10.0 3)) (str (rem 5.5 2)) (str (mod -7.5 2))]))
  (is (= ["3M" "1M" "2M"] [(pr-str (quot 7M 2M)) (pr-str (rem 7M 2M)) (pr-str (mod -1M 3M))]))
  (is (= "6" (str (quot 3 1/2))))
  (is (= :ae (try (quot 10 0) (catch ArithmeticException _ :ae))))
  (is (= :nfe (try (quot ##Inf 1) (catch NumberFormatException _ :nfe))))
  (is (= ["2.0" "1" "1M"] [(str (max 1 2.0)) (str (min 1 2.0)) (pr-str (min 1M 2))]))
  (is (= "1.50" (str (max 1.5M 1.50M))))
  (is (NaN? (max 1.0 ##NaN)))
  (is (= ["5" "5.5" "1/2"] [(str (abs -5)) (str (abs -5.5)) (pr-str (abs -1/2))])))

(deftest the-exceptions-of-the-arithmetic
  (is (= "Divide by zero" (try (/ 1 0) (catch ArithmeticException e (.getMessage e)))))
  (is (= :cce (try (+ 1 "a") (catch ClassCastException _ :cce))))
  (is (= :npe (try (inc nil) (catch NullPointerException _ :npe))))
  (is (= :iae (try (even? 1.5) (catch IllegalArgumentException _ :iae))))
  (is (= [true true true true] [(even? 4) (odd? 3N) (zero? 0.0) (zero? 0M)]))
  (is (= [true true] [(pos? 1/2) (neg? -1.5M)])))

(deftest casts-and-constructors
  (is (= ["1" "3" "127" "97"] [(str (long 1.5)) (str (int 3.7)) (str (byte 127)) (str (long \a))]))
  ;; unit N (UN §2.1 D4, D5): a cast answers the wasm instruction's — a long wraps to the width (i32.wrap_i64,
  ;; i64.extend8_s), a Double saturates (i32.trunc_sat_f64_s). Before: (byte 128) "Value out of range for byte: 128",
  ;; (int 2147483648) "integer overflow", (int 2.5e9) "Value out of range for int: 2.5E9", as the JVM's
  (is (= [-128 -2147483648 2147483647] [(byte 128) (int 2147483648) (int 2.5e9)]))
  (is (= ["-56" "-25536" "-1294967296" "9223372036854775807" "0"]
         [(str (unchecked-byte 200)) (str (unchecked-short 40000)) (str (unchecked-int 3000000000))
          (str (unchecked-long 1e300)) (str (unchecked-long ##NaN))]))
  (is (= \A (unchecked-char 65)))
  (is (= ["3N" "123N" "9999999999999999999N" "3N"]
         [(pr-str (bigint 3.7)) (pr-str (bigint "123")) (pr-str (bigint "9999999999999999999")) (pr-str (bigint 7/2))]))
  (is (= :nfe (try (bigint "abc") (catch NumberFormatException _ :nfe))))
  (is (= ["3M" "1.5M" "3.5M" "1E+3M"] [(pr-str (bigdec 3)) (pr-str (bigdec "1.5")) (pr-str (bigdec 3.5)) (pr-str (bigdec "1e3"))]))
  (is (= ["11/10" "3/2" "1"] [(pr-str (rationalize 1.1)) (pr-str (rationalize 1.5M)) (str (rationalize 1.0))]))
  (is (= ["3" "4"] [(str (numerator 3/4)) (str (denominator 3/4))]))
  (is (= :cce (try (numerator 1) (catch ClassCastException _ :cce))))
  (is (= ["3.0" "5"] [(str (double 3)) (str (num 5))]))
  (is (= :cce (try (num "x") (catch ClassCastException _ :cce))))
  (is (= ["5" "-3" "1"] [(str (unchecked-add-int 2 3)) (str (unchecked-divide-int -7 2)) (str (unchecked-remainder-int 7 2))])))

(deftest arithmetic-in-value-position
  (is (= "6" (str (reduce + [1 2 3]))))
  (is (= "24" (str (apply * [1 2 3 4]))))
  (is (= "(2 3 4)" (pr-str (map inc [1 2 3]))))
  (is (= "3M" (pr-str (reduce max [1M 3M 2M]))))
  (is (= "6.0" (str (reduce + 0.0 [1 2 3]))))
  (is (= "0" (str (+))))
  (is (= "-5" (str (apply - [5])))))

;; Slice 4, equality and order across the kinds (program-runtime.wat n_equal / peq / num-equiv / pcmpf / pcompare /
;; nhash): `=` is Numbers.equal — one category (integer: a Long or a BigInt; floating; ratio; decimal) and one value;
;; `==` is Numbers.equiv, the values across the categories; compare, sort and < > order the values exactly; `hash` is
;; Clojure's hasheq. Before slice 4 (the board at main 3c0c9d39): (= 1 1.0) true, (== 1 :a) trapped, (hash 42)
;; 1078263808.
(deftest equality-across-the-kinds
  (is (= [false true false false] [(= 1 1.0) (= 1 1N) (= 1/2 0.5) (= 1 1M)]))
  (is (= [true true] [(= 1.0M 1.00M) (= 0.0 -0.0)]))
  (is (false? (= 1 1 1.0)))
  (is (= [false true] [(= [1] [1.0]) (= [1 2N] [1N 2])]))
  (is (not= 1 1.0))
  (is (= [true true true true] [(== 1 1.0) (== 1/2 0.5) (== 1 1M) (== 1 1N 1.0 1M)]))
  (is (not (== ##NaN ##NaN)))
  (is (= :cce (try (== 1 :a) (catch ClassCastException _ :cce)))))

(deftest order-across-the-kinds
  (is (= [0 -1 1 0] [(compare 1.0M 1.00M) (compare 1.5M 2.5M) (compare 1 1/2) (compare 1 1.0)]))
  (is (= [1M 2M 3M] (vec (sort [3M 1M 2M]))))
  (is (= [1/3 0.5 2N 3] (vec (sort [3 0.5 2N 1/3]))))
  (is (< 9007199254740992 9007199254740993))
  (is (< 1/3 0.34 1/2 1N 1.5M))
  (is (= [false false false false] [(< 1 ##NaN) (> 1 ##NaN) (<= ##NaN 1) (>= ##NaN ##NaN)]))
  (is (= :cce (try (< 1 "a") (catch ClassCastException _ :cce)))))

;; `hash` is eve's scheme (program_runtime.vs "Merkle Phase 2", operator 2026-11-23: "Yes, eve hashes"), so a value
;; hashes alike in a VS program and on every eve host — not clojure.lang.Murmur3's numbers. What Clojure promises is
;; that = values hash alike (its own numbers changed in 1.6); each row below is true on JVM Clojure 1.12.0.
(deftest hash-across-the-kinds
  (is (= (hash 42) (hash 42N)))
  (is (= (hash -7) (hash -7N)))
  (is (= (hash 9223372036854775807) (hash 9223372036854775807N)))
  (is (= (hash 1/2) (hash (/ 2 4))))
  (is (= (hash 0.0) (hash -0.0)) "(= 0.0 -0.0), so their hashes are equal")
  (is (= (hash 5N) (hash 5)))
  (is (= (hash 1.5M) (hash 1.50M))))

;; The slice-4 fixes and slice 5 (MEASURED on chain s4): a Double key that `get` finds as `assoc` keyed it (the
;; emitter's inline key minter keyed a FLOAT64 by its double, $k7tokey by its class); `apply` of the tower's folded fns
;; past three items; comparisons exact across the kinds in a test position (the emitter's inline compare read a boxed
;; Ratio or BigDecimal as its address); the bit operations on 64-bit longs with Clojure's operand contract; rand,
;; rand-int, rand-nth; range over the tower.
(deftest keys-and-apply-across-the-kinds
  (is (= [:a nil :b nil] [(get {1.5 :a} 1.5) (get {1 :a} 1.0) (get {1.0 :b} 1.0) (get {1.0 :b} 1)]))
  (is (= [10 24 4 1] [(apply + [1 2 3 4]) (apply * [1 2 3 4]) (apply max [1 2 3 4]) (apply min [4 3 2 1])]))
  (is (= [true false true] [(apply < [1 2 3 4]) (apply > [1 2 3 4]) (apply == [1 1.0 1N 1M])])))

(deftest comparisons-in-a-test-position
  (is (= [:lt :lt :lt :ge :lt] [(if (< 1/3 1/2) :lt :ge) (if (< 1.5M 2.5M) :lt :ge)
                                (let [x 9007199254740992 y (inc x)] (if (< x y) :lt :ge))
                                (if (< 2 1N) :lt :ge) (if (<= 1 1.0 1N) :lt :ge)]))
  (is (= :npe (try (if (< 1 nil) :lt :ge) (catch NullPointerException _ :npe)))))

(deftest bit-operations-on-longs
  (is (= [17179869183 4611686018427387904 9223372036854775807 4611686018427387902]
         [(unsigned-bit-shift-right -1 30) (bit-shift-left 1 62) (unsigned-bit-shift-right -1 1)
          (unsigned-bit-shift-right -8 2)]))
  (is (= [1 -9223372036854775808 -1] [(bit-and Long/MAX_VALUE 1) (bit-or Long/MIN_VALUE 0) (bit-xor Long/MAX_VALUE Long/MIN_VALUE)]))
  (is (= [0 9223372036854775807 -2 true 7] [(bit-clear Long/MIN_VALUE 63) (bit-clear -1 63) (bit-clear -1 0) (bit-test 5 2)
                                           (bit-or 1 2 4)]))
  (is (= "bit operation not supported for: class java.lang.Double"
         (try (bit-or 1.5 1) (catch IllegalArgumentException e (.getMessage e)))))
  (is (= [:iae :iae :npe] [(try (bit-and 1 :a) (catch IllegalArgumentException _ :iae))
                          (try (apply bit-xor [1 2N]) (catch IllegalArgumentException _ :iae))
                          (try (bit-not nil) (catch NullPointerException _ :npe))])))

(deftest rand-and-range-over-the-tower
  (is (every? #(and (double? %) (<= 0.0 %) (< % 1.0)) (map (fn [_] (rand)) (range 100))))
  (is (every? #(and (int? %) (<= 0 %) (< % 5)) (map (fn [_] (rand-int 5)) (range 100))))
  (is (contains? #{:a :b :c} (rand-nth [:a :b :c])))
  (is (= [1/2 3/2 5/2] (vec (range 1/2 3))))
  (is (= [0 0.25 0.5 0.75] (vec (range 0 1 0.25))))
  (is (= :cce (try (range "a") (catch ClassCastException _ :cce)))))

;; parse-double reads Java's hexadecimal floating literals (Double.valueOf's grammar: 0x / 0X, hex digits with an
;; optional '.', a required p / P binary exponent, an optional d / f suffix). Before: nil.
(deftest parse-double-hex-floats
  (is (= [31.0 3.0 -0.5 1.0 0.0] [(parse-double "0x1fp0") (parse-double "0x1.8p1") (parse-double "-0x1p-1")
                                  (parse-double " 0X1P0d ") (parse-double "0x0p5")]))
  (is (= [nil nil nil] [(parse-double "0x1.8") (parse-double "0xp1") (parse-double "0x1p")])))

;; Slice 6. A user namespace's `=` and `not=` are Clojure's (vs.core/num-equals: numbers by Numbers.equal, so
;; collections element by element); the language's own namespaces keep the equality their shims are written to —
;; MEASURED on chain s5, whose every program `=` was strict: java.lang.StrictMath's `(= d 0)` false for -0.0, so
;; (Math/signum -0.0) answered -1.0 and (Double/doubleToLongBits 0.0) never ended. A sorted map or set finds a number
;; by `compare` (chain s5: (get (sorted-map 1 :a) 1.0) nil). with-precision rounds BigDecimal arithmetic to its
;; MathContext (before: RUN-TRIP with-precision*).
(deftest equality-is-clojures-in-a-user-namespace
  (is (= [false false true true false true]
         [(= 1 1.0) (= [1] [1.0]) (not= 1 1.0) (= 1 1N) (= {:a 1} {:a 1.0}) (= 0.5M 0.50M)]))
  (is (= [true false true true false]
         [(apply = [1 1 1 1]) (apply = [1 1 1 1.0]) (apply not= [1 1 1 2]) (= 1) (not= 2)])))

(deftest sorted-collections-find-a-number-by-compare
  (is (= [:a true :a] [(get (sorted-map 1 :a) 1.0) (contains? (sorted-set 1) 1.0) ((sorted-map 1 :a) 1.0)]))
  (is (= [{1 :b} #{1} {} #{}] [(assoc (sorted-map 1 :a) 1.0 :b) (conj (sorted-set 1) 1.0)
                               (dissoc (sorted-map 1 :a) 1.0) (disj (sorted-set 1) 1.0)]))
  (is (= ["{1 :b}" "#{1}"] [(pr-str (assoc (sorted-map 1 :a) 1.0 :b)) (pr-str (conj (sorted-set 1) 1.0))]))
  (is (= [nil false] [(get {1 :a} 1.0) (contains? #{1} 1.0)])))

(deftest with-precision-rounds-bigdecimal-arithmetic
  (is (= [2M -1M 1M -2M 2M 1M]
         [(with-precision 1 :rounding UP (* 1.1M 1M)) (with-precision 1 :rounding CEILING (* -1.1M 1M))
          (with-precision 1 :rounding DOWN (* 1.9M 1M)) (with-precision 1 :rounding FLOOR (* -1.9M 1M))
          (with-precision 1 :rounding HALF_EVEN (* 2.5M 1M)) (with-precision 1 :rounding HALF_DOWN (* 1.5M 1M))]))
  (is (= ["0.3333" "0.25" "-1.3" "1.1"]
         [(str (with-precision 4 (/ 1M 3M))) (str (with-precision 4 (/ 1M 4M))) (str (with-precision 2 (- 1.25M)))
          (str (do (with-precision 1 (* 1.1M 1M)) (* 1.1M 1M)))]))
  (is (= 10M (with-precision 1 (+ 9.6M 0M))))
  (is (= [:ae 2M] [(try (with-precision 1 :rounding UNNECESSARY (* 1.5M 1M)) (catch ArithmeticException _ :ae))
                  (with-precision 1 :rounding UNNECESSARY (* 2M 1M))])))

(deftest negative-zero-through-the-java-math-shims
  (is (= ["-2.0" "-0.0" "0.0" "-0.0" "0.0"]
         [(str (Math/copySign 2.0 -0.0)) (str (Math/signum -0.0)) (str (Math/max -0.0 0.0)) (str (Math/min -0.0 0.0))
          (str (Math/abs -0.0))])))

;; Slice 6, primitive RETURN hints: ^long / ^double on an arity's param vector or on the fn's name convert the
;; arity's value as Clojure's prim fn returns it — the Number cast, then longValue / doubleValue (a BigInt's low 64
;; bits, a double saturated with NaN 0, a Ratio truncated). A recur in a hinted arity still recurs it. Before: the
;; value came back unconverted.
(defn ^long pkt-ret-long [x] x)
(defn pkt-ret-dbl ^double [x] x)
(defn ^long pkt-count-down [n acc] (if (zero? n) acc (recur (dec n) (inc acc))))
(deftest primitive-return-hints
  (is (= [0 5 -9223372036854775808 3] [(pkt-ret-long 18446744073709551616N) (pkt-ret-long 18446744073709551621N)
                                       (pkt-ret-long 9223372036854775808N) (pkt-ret-long 7/2)]))
  (is (= [9223372036854775807 0] [(pkt-ret-long ##Inf) (pkt-ret-long ##NaN)]))
  (is (= [5.0 2.5] [(pkt-ret-dbl 5) (pkt-ret-dbl 5/2)]))
  (is (= [:cce :npe] [(try (pkt-ret-long :a) (catch ClassCastException _ :cce))
                      (try (pkt-ret-long nil) (catch NullPointerException _ :npe))]))
  (is (= [0 10] [((fn ^long [x] x) 18446744073709551616N) (pkt-count-down 10 0)])))

;; The final verification's two (slice 7): $eqv_m's identity test answered (= ##NaN ##NaN) true (board row c3016, green
;; on BASE) — NaN is unequal to itself under Numbers.equal, in its own box too; and a hinted return of nil threw
;; ClassCastException "class java.lang.Object" (the hint's loop rebinds nil to a NIL block) where Clojure throws
;; NullPointerException. The class is read off the exception: `catch` does not tell the classes apart yet (A3).
(deftest nan-is-unequal-to-itself-and-a-nil-cast-throws-npe
  (is (= [false true false true false]
         [(= ##NaN ##NaN) (not= ##NaN ##NaN) (== ##NaN ##NaN) (let [v [##NaN]] (= v v)) (= [##NaN] [##NaN])]))
  (is (= ["java.lang.NullPointerException" "java.lang.ClassCastException" "java.lang.NullPointerException"]
         [(try (pkt-ret-long nil) (catch Exception e (str (.getName (class e)))))
          (try (pkt-ret-long :a) (catch Exception e (str (.getName (class e)))))
          (try (unchecked-long nil) (catch Exception e (str (.getName (class e)))))])))
