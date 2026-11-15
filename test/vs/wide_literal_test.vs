(ns wide-literal-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Numeric literals past i32 (FIXES.md D1). An integral one, 2^31 <= |d| < 2^53 (IR kind 8, NUMSTR), is folded at compile
;; time to an f64 constant by the kernel's stage-4 pre-pass; it was a `(parse-number "<text>")` call run on every
;; evaluation. A float literal of magnitude >= 2^31 (IR kind 6) used as an arithmetic, comparison, bit-op or `inc`/`dec`
;; operand trapped the compiler (`integer overflow` in vs.jit-wasm/-acc-append, D1-pre), and the fold sends every wide
;; integral literal down that path too. Every use below must compile and keep the value the run-time parse gave. A user
;; namespace computes as Clojure does (UP1 A2): a Double operand makes a Double, a long stays a long, a bit op takes
;; longs only — every expectation below is Clojure's (MEASURED: this file run under babashka, 66 assertions).

;; the SHA-256 shape that showed the cost: a 32-bit wrapping add over doubles
(defn add32 [a b]
  (let [s (+ a b)]
    (if (>= s 2147483648.0) (- s 4294967296.0) (if (< s -2147483648.0) (+ s 4294967296.0) s))))

(defn wide-ge [s] (if (>= s 2147483648.5) 1 2))
(defn wide-arg [v] (+ v 4294967296.0))
(defn wide-ret [] 4294967296.0)
(def big 12345678901234567890N)

(deftest arithmetic
  (is (= 4294967297.0 (+ 1.0 4294967296.0)))
  (is (= 4294967297.0 (+ 1 4294967296.0)))
  (is (= 2147483649.5 (+ 1.0 2147483648.5)))
  (is (= -2147483650.0 (- -2147483649.0 1.0)))
  (is (= -2147483649 (- 0 2147483649)))
  (is (= 4294967296.0 (* 2147483648.0 2)))
  (is (= 2147483648.0 (/ 4294967296.0 2)))
  (is (= 705082704 (- 5000050000 4294967296)))
  (is (= 9007199254740991 (+ 9007199254740990 1)))
  (is (= 0.0 (- 2147483648.5 2147483648.5)))
  (is (= (+ 1.0e300 1.0e300) (* 2.0 1.0e300))))

(deftest comparison
  (is (< 2147483647 2147483648))
  (is (> 4294967296.0 -2147483649.0))
  (is (>= 2147483648.5 2147483648.0))
  (is (<= -2147483649.0 -2147483648))
  (is (not (< 4294967296.0 2147483648.0)))
  (is (> 1.0e300 9007199254740991))
  (is (= 1 (wide-ge 2147483648.5)))
  (is (= 1 (wide-ge 4294967296.0)))
  (is (= 2 (wide-ge 2147483648.0)))
  (is (= 2 (wide-ge -2147483649.0))))

(deftest bit-ops
  (is (= 255 (bit-and 4294967295 255)))
  (is (= 4294967294 (bit-xor 4294967295 1)))
  (is (= 2147483649 (bit-or 2147483648 1)))
  (is (= :iae (try (bit-and 2147483648.0 127) (catch IllegalArgumentException _ :iae))))   ;; a Double operand
  (is (= :iae (try (bit-or 4294967296.0 1) (catch IllegalArgumentException _ :iae)))))

(deftest case-dispatch
  (is (= :two (case 2147483648 4294967296 :four 2147483648 :two :no)))
  (is (= :no (case 4294967296.0 4294967296 :four 2147483648 :two :no)))   ;; a Double is no Long's case
  (is (= :neg (case -5000050000 -5000050000 :neg :no)))
  (is (= :no (case 2147483649 4294967296 :four 2147483648 :two :no)))
  (is (= :yes (let [x 5000050000] (case x 5000050000 :yes :no)))))

(deftest inc-dec
  (is (= 9007199254740991 (inc 9007199254740990)))
  (is (= -2147483650 (dec -2147483649)))
  (is (= 2147483648 (inc 2147483647)))
  (is (= 4294967297.0 (inc 4294967296.0)))
  (is (= 2147483647.5 (dec 2147483648.5))))

(deftest let-if-loop
  (is (= 10000100000 (let [y 5000050000] (* y 2))))
  (is (= 8589934592.0 (let [y 4294967296.0 z 2] (* y z))))
  (is (= 4294967297 (let [x 5000050000] (if (> x 4294967296) 4294967297 2147483648))))
  (is (= 2147483648 (let [x 1] (if (> x 4294967296) 4294967297 2147483648))))
  (is (= 12884901888.0 (loop [i 0 acc 0.0] (if (< i 3) (recur (+ i 1) (+ acc 4294967296.0)) acc))))
  (is (= 4 (loop [s 0 n 0] (if (>= s 4294967296.0) n (recur (+ s 1073741824) (inc n)))))))

(deftest closures-and-hofs
  (is (= 2147483649 (let [g (fn [v] (+ v 2147483648))] (g 1))))
  (is (= 705082704.0 (let [w 4294967296.0 g (fn [v] (- v w))] (g 5000050000))))
  (is (= [0 705082704] (mapv (fn [v] (- v 4294967296)) [4294967296 5000050000])))
  (is (= [4294967297.0 2147483649.5] (mapv (fn [v] (+ v 1.0)) [4294967296.0 2147483648.5])))
  (is (= 4294967297.0 (wide-arg 1)))
  (is (= 4294967296.0 (wide-ret)))
  (is (= 12147583648 (reduce + [5000050000 5000050000 2147483648]))))

(deftest add32-wraps
  (is (= 3 (add32 1 2)))
  (is (= 2147483647 (add32 2147483647 0)))
  (is (= -2147483648.0 (add32 2147483647 1)))   ;; a wrap computes over the doubles: a Double
  (is (= -2.0 (add32 2147483647 2147483647)))
  (is (= -2147483648 (add32 -2147483648 0)))
  (is (= 2147483647.0 (add32 -2147483648 -1)))
  (is (= 0.0 (add32 -2147483648 -2147483648)))
  (is (= -1 (add32 -2147483648 2147483647))))

;; as Clojure prints them (UP1 A2): a float literal a java.lang.Double, an integer literal a Long of its exact digits
;; (they printed "4294967296" and the nearest double's "9007199254740992")
(deftest printed-values
  (is (= "4.294967296E9" (str 4294967296.0)))
  (is (= "-2147483649" (str -2147483649)))
  (is (= "9007199254740991" (str 9007199254740991)))
  (is (= "9007199254740993" (str 9007199254740993)))
  (is (= "[2147483648 4.294967296E9]" (pr-str [2147483648 4294967296.0]))))

;; a BIGINT literal (IR kind 9) is not folded: it stays a bigint with its exact digits
(deftest bigint-stays-bigint
  ;; `type` is Clojure's (the Java lowering's vs.interop/type-of: the :type metadata, else the class)
  (is (= clojure.lang.BigInt (type big)))
  (is (= "12345678901234567890" (str big)))
  (is (= "12345678901234567890" (str 12345678901234567890N)))
  (is (not= clojure.lang.BigInt (type 4294967296.0))))
