;; vs-test-timeout: 240
(ns l10.dec-bigint-test
  (:require [clojure.test :refer [deftest is testing]]))

;; post-dec-bigint (L10 numerics; the reader's decimal integer arm) — a DECIMAL integer token past a long, without an N, reads from
;; its digits as a BigInt, never through a double. The hand-off of post-hex-bigint said 9223372036854775808 "still reads the
;; rt-int-token BIGF/double path". MEASURED on the committed builder instead (read-string at run time AND program literals AND
;; macro-passed / quoted / collection-nested literals): every row below already holds — rt-int-token answers a program's
;; read-string the BIGINT block built from the token's digits (bigl, program_runtime.vs int_tok) and the compiler a BIGF whose
;; BIGINT block the analyzer's num-literal-node emits; the double r the reader computes is the JS-number value only. So this
;; file is a PIN (green at the base, no producer change), not a red-first. Every expectation is JVM Clojure 1.12.0's LispReader,
;; read on this box (java -cp clojure-1.12.0.jar clojure.main; the receipt is in the commit body):
;;   9223372036854775808    => 9223372036854775808N (BigInt)     -9223372036854775809 => -9223372036854775809N (BigInt)
;;   9223372036854775807    => 9223372036854775807  (Long)       -9223372036854775808 => -9223372036854775808  (Long)
;;   1234567890123456789012345678901234567890 => the same N (BigInt, 40 digits)    99999999999999999999 => 99999999999999999999N
;;   9007199254740993       => 9007199254740993 (Long, past 2^53 and exact)
;;   1e20                   => 1.0E20 (Double)                   10N => 10N (BigInt)

(defn- big? [x] (vs.core/rt-bigint? x))
(defn- rd [s] (read-string s))

(deftest dec-just-past-a-long-is-a-bigint
  (testing "9223372036854775808 and -9223372036854775809: the first integers past the long range"
    (is (big? (rd "9223372036854775808")))
    (is (= "9223372036854775808N" (pr-str (rd "9223372036854775808"))))
    (is (= 9223372036854775808N (rd "9223372036854775808")))
    (is (big? (rd "-9223372036854775809")))
    (is (= "-9223372036854775809N" (pr-str (rd "-9223372036854775809"))))
    (is (= -9223372036854775809N (rd "-9223372036854775809")))
    (is (= "9223372036854775808N" (pr-str (rd "+9223372036854775808"))))))

(deftest dec-forty-digits-exact
  (testing "a 40-digit decimal reads exactly, both signs, and the 20-digit all-nines"
    (is (big? (rd "1234567890123456789012345678901234567890")))
    (is (= "1234567890123456789012345678901234567890N" (pr-str (rd "1234567890123456789012345678901234567890"))))
    (is (= "-1234567890123456789012345678901234567890N" (pr-str (rd "-1234567890123456789012345678901234567890"))))
    (is (= "99999999999999999999N" (pr-str (rd "99999999999999999999"))))
    (is (= "100000000000000000000N" (pr-str (rd "100000000000000000000"))))
    (is (= "18446744073709551616N" (pr-str (rd "18446744073709551616"))))))

(deftest dec-within-a-long-stays-a-long
  (testing "the long boundary, both signs, past 2^53 and exact"
    (is (not (big? (rd "9223372036854775807"))))
    (is (= "9223372036854775807" (pr-str (rd "9223372036854775807"))))
    (is (not (big? (rd "-9223372036854775808"))))
    (is (= "-9223372036854775808" (pr-str (rd "-9223372036854775808"))))
    (is (= "9007199254740993" (pr-str (rd "9007199254740993"))))
    (is (= "-9007199254740993" (pr-str (rd "-9007199254740993"))))
    (is (= 3000000000 (rd "3000000000")))
    (is (= 42 (rd "42")))))

(deftest float-literal-stays-a-double
  (testing "1e20 is the Double 1.0E20, not an integer"
    (is (not (big? (rd "1e20"))))
    (is (double? (rd "1e20")))
    (is (= "1.0E20" (pr-str (rd "1e20"))))
    (is (= "1.0E20" (pr-str (rd "100000000000000000000.0"))))))

(deftest dec-n-suffix-exact
  (testing "10N and a past-a-long N read exactly, as they did"
    (is (big? (rd "10N")))
    (is (= "10N" (pr-str (rd "10N"))))
    (is (= "123456789012345678901234567890N" (pr-str (rd "123456789012345678901234567890N"))))
    (is (= "9223372036854775808N" (pr-str (rd "9223372036854775808N"))))))

(defmacro ^:private dec-id [x] x)

(deftest dec-program-literals
  (testing "the same rows as COMPILED literals (the analyzer's path), bare, quoted, nested and macro-passed"
    (is (big? 9223372036854775808))
    (is (= "9223372036854775808N" (pr-str 9223372036854775808)))
    (is (= "-9223372036854775809N" (pr-str -9223372036854775809)))
    (is (= "1234567890123456789012345678901234567890N" (pr-str 1234567890123456789012345678901234567890)))
    (is (= "9223372036854775808N" (pr-str '9223372036854775808)))
    (is (= "[9223372036854775808N -9223372036854775809N]" (pr-str [9223372036854775808 -9223372036854775809])))
    (is (= "9223372036854775808N" (pr-str (dec-id 9223372036854775808))))
    (is (= 9223372036854775808 9223372036854775808N))
    (is (= "9223372036854775807" (pr-str 9223372036854775807)))
    (is (= "-9223372036854775808" (pr-str -9223372036854775808)))
    (is (= "1.0E20" (pr-str 1e20)))
    (is (= "10N" (pr-str 10N)))))
