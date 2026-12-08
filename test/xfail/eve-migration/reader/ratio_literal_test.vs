;; gaps: EM4-RATIO · constraints: EM4 held half (program_runtime.vs $ratl)
;; ratio_literal_test.vs — EM4 held half (2026-10-20 ET): a ratio literal whose numerator or denominator is past 18
;; digits reads as Clojure reads it — Numbers.divide(BigInteger, BigInteger): reduced, the sign on the numerator, a
;; whole result a Long when it fits, else a BigInt. Red-first: the committed builder's reader traps on the first such
;; literal (program_runtime.vs $ratl's i64 narrowing; seed ../probes/ratio_literal_19_digits.vs), so this file does
;; not compile there. eve's numeric-tags test holds -1/340282366920938463463374607431768211456.
;; JVM Clojure 1.12: every assertion passes.
(ns em4.ratio-literal-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest a-ratio-literal-past-18-digits-reads
  (is (= (/ 1 1000000000000000000N) 1/1000000000000000000))
  (is (ratio? 1/1000000000000000000))
  (is (= (/ -1 340282366920938463463374607431768211456N) -1/340282366920938463463374607431768211456))
  (is (= "-1/340282366920938463463374607431768211456" (pr-str -1/340282366920938463463374607431768211456)))
  (testing "reduced; a whole result a Long when it fits, else a BigInt"
    (is (= 1/2 5000000000000000000/10000000000000000000))
    (is (= 5 10000000000000000000/2000000000000000000))
    (is (integer? 10000000000000000000/2000000000000000000))
    (is (= 18446744073709551616N 36893488147419103232/2)))
  (testing "18 digits read as before"
    (is (= (/ 1 999999999999999999N) 1/999999999999999999))
    (is (= 2 4/2))))
