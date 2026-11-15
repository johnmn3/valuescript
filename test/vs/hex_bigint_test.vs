;; vs-test-timeout: 240
(ns l10.hex-bigint-test
  (:require [clojure.test :refer [deftest is testing]]))

;; post-hex-bigint (L10 numerics; the reader's radix arms) — a hex / radix integer token past a long is read through a
;; double. MEASURED on the committed builder (read-string at run time; the post-js-aegis report's finding): "0xffffffffffffffffN"
;; reads 18446744073709552000N, "0xffffffffffffffff" reads the double 18446744073709552000, "2r" + 64 ones, "8r1777777777777777777777"
;; and "36rzzzzzzzzzzzzzzzzzz" read doubles, "07777777777777777777777" reads 73786976294838210000. Every expectation below is JVM
;; Clojure 1.12.0's LispReader, read on this box (java -cp clojure-1.12.0.jar clojure.main; the receipt is in the commit body):
;;   0xffffffffffffffffN  => 18446744073709551615N (BigInt)       0xffffffffffffffff  => 18446744073709551615N (BigInt: a
;;   0x7fffffffffffffff   => 9223372036854775807   (Long)         radix token whose value is past a long is a BigInt with or
;;   0x8000000000000000   => 9223372036854775808N  (BigInt)       without N)
;;   -0x8000000000000000  => -9223372036854775808  (Long)         -0x8000000000000001 => -9223372036854775809N
;;   2r10N                => error (N is no radix suffix)          36rZZN => 46643 (N is the digit 23 in radix 36)
;;   0x1_0000N            => error (the underscore is no digit)    the 256-bit 0xFFF...F (64 digits) N => 2^256-1 N
;; The tokens are read by read-string, so the reader under test is the builder's `vs.reader` member: the committed builder
;; FAILS this file; `toolchain/member-check <dir> src/vs/reader.vs -- <this file>` runs it green over the reader in this tree.

(defn- big? [x] (vs.core/rt-bigint? x))
(defn- rd [s] (read-string s))
(defn- bad? [s] (try (read-string s) false (catch :default _ true)))

(deftest hex-n-64-bit-exact
  (testing "0xffffffffffffffffN"
    (is (big? (rd "0xffffffffffffffffN")))
    (is (= "18446744073709551615N" (pr-str (rd "0xffffffffffffffffN"))))
    (is (= 18446744073709551615N (rd "0xffffffffffffffffN")))))

(deftest hex-n-past-64-bit-exact
  (testing "2^64 N, a 128-bit and a 256-bit all-ones N"
    (is (= "18446744073709551616N" (pr-str (rd "0x10000000000000000N"))))
    (is (= 18446744073709551616N (rd "0x10000000000000000N")))
    (is (= "340282366920938463463374607431768211455N" (pr-str (rd "0xffffffffffffffffffffffffffffffffN"))))
    (is (= "115792089237316195423570985008687907853269984665640564039457584007913129639935N"
           (pr-str (rd "0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFN"))))
    (is (= 255N (rd "0xffN")))))

(deftest hex-n-small-and-signed
  (testing "0xffN 255N; the sign; zero"
    (is (= "255N" (pr-str (rd "0xffN"))))
    (is (= "-255N" (pr-str (rd "-0xffN"))))
    (is (= "255N" (pr-str (rd "+0xffN"))))
    (is (= "0N" (pr-str (rd "0x0N"))))
    (is (= "-18446744073709551615N" (pr-str (rd "-0xffffffffffffffffN"))))))

(deftest hex-without-n-past-a-long-is-a-bigint
  (testing "JVM: a hex token whose value is past a long is a BigInt (bitLength >= 64)"
    (is (big? (rd "0xffffffffffffffff")))
    (is (= "18446744073709551615N" (pr-str (rd "0xffffffffffffffff"))))
    (is (= "9223372036854775808N" (pr-str (rd "0x8000000000000000"))))
    (is (= "18446744073709551616N" (pr-str (rd "0x10000000000000000"))))
    (is (= "-9223372036854775809N" (pr-str (rd "-0x8000000000000001"))))))

(deftest hex-within-a-long-stays-a-long
  (testing "the long boundary, both signs, and the plain small tokens"
    (is (not (big? (rd "0x7fffffffffffffff"))))
    (is (= "9223372036854775807" (pr-str (rd "0x7fffffffffffffff"))))
    (is (not (big? (rd "-0x8000000000000000"))))
    (is (= "-9223372036854775808" (pr-str (rd "-0x8000000000000000"))))
    (is (= 255 (rd "0x00ff")))
    (is (= 255 (rd "0xFF")))
    (is (= -255 (rd "-0xff")))))

(deftest radix-tokens-past-a-long
  (testing "NrDIGITS: past a long is a BigInt, within it a Long"
    (is (= "18446744073709551615N" (pr-str (rd "2r1111111111111111111111111111111111111111111111111111111111111111"))))
    (is (big? (rd "2r1111111111111111111111111111111111111111111111111111111111111111")))
    (is (= "9223372036854775807" (pr-str (rd "2r111111111111111111111111111111111111111111111111111111111111111"))))
    (is (= "-9223372036854775808" (pr-str (rd "-2r1000000000000000000000000000000000000000000000000000000000000000"))))
    (is (= "18446744073709551615N" (pr-str (rd "8r1777777777777777777777"))))
    (is (= "10314424798490535546171949055N" (pr-str (rd "36rzzzzzzzzzzzzzzzzzz"))))
    (is (= "10314424798490535546171949055N" (pr-str (rd "36rZZZZZZZZZZZZZZZZZZ"))))))

(deftest octal-token-past-a-long
  (testing "a leading-0 octal integer is the same radix fold"
    (is (= "73786976294838206463N" (pr-str (rd "07777777777777777777777"))))))

(deftest radix-n-is-no-suffix
  (testing "N after a radix token: an error below radix 24, the digit 23 from radix 24 on"
    (is (bad? "2r10N"))
    (is (= 46643 (rd "36rZZN")))
    (is (not (big? (rd "36rZZN"))))))

(deftest hex-with-an-underscore-is-invalid
  (testing "0x1_0000N is an error (it was before too; the fix must not accept it)"
    (is (bad? "0x1_0000N"))
    (is (bad? "0x_52"))))
