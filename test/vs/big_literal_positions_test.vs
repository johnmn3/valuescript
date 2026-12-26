;; vs-test-timeout: 240
;; AN INTEGER LITERAL PAST A LONG, WRITTEN WITHOUT ITS N, in every place a program writes a literal. Clojure reads
;; 9223372036854775808 as the BigInt 9223372036854775808N; the compiler reads it as a BIGF (analyzer.vs num-literal-node).
;; MEASURED before (pair 7e9b17a4afec7c58, 2026-12-25; `vs -e`, one form each): each row below printed a piece of the
;; program's text, answered false / :miss, or trapped; the same rows with an N, in hex (0xFFFFFFFFFFFFFFFF), in a radix
;; (16r…), a ratio or a BigDecimal answered. The producer is the tally's edge walk (bigf_edge_test.vs).
(ns big-literal-positions-test
  (:require [clojure.test :refer [deftest is testing]]))

(def past-def 12345678901234567890)
(defn- past-defn [] 12345678901234567890)
(defn- past-arg [x] (str x))
(defmacro ^:private past-macro [x] `(str ~x))

(deftest the-token-itself
  (testing "just past a long, both signs, a plus, and many digits"
    (is (= "9223372036854775808N" (pr-str 9223372036854775808)))
    (is (= "-9223372036854775809N" (pr-str -9223372036854775809)))
    (is (= "9223372036854775808N" (pr-str +9223372036854775808)))
    (is (= "123456789012345678901234567890N" (pr-str 123456789012345678901234567890))))
  (testing "it is the N literal's value"
    (is (= 12345678901234567890 12345678901234567890N))
    (is (= 0 (compare 12345678901234567890 12345678901234567890N))))
  (testing "the longs beside it stay longs"
    (is (= "9223372036854775807" (pr-str 9223372036854775807)))
    (is (= "-9223372036854775808" (pr-str -9223372036854775808)))))

(deftest in-a-collection
  (is (= "[12345678901234567890N 1]" (pr-str [12345678901234567890 1])))
  (is (= "{:a 12345678901234567890N}" (pr-str {:a 12345678901234567890})))
  (is (= :v (get {12345678901234567890 :v} 12345678901234567890N)))
  (is (contains? #{12345678901234567890} 12345678901234567890N))
  (is (= "[[[12345678901234567890N]]]" (pr-str [[[12345678901234567890]]]))))

(deftest quoted
  (is (= "12345678901234567890N" (pr-str '12345678901234567890)))
  (is (= "(12345678901234567890N)" (pr-str '(12345678901234567890))))
  (is (= "[12345678901234567890N]" (pr-str '[12345678901234567890])))
  (is (= "{:k 12345678901234567890N}" (pr-str '{:k 12345678901234567890}))))

(deftest in-a-form
  (testing "let, if, fn, def, defn, a call's argument"
    (is (= 12345678901234567890N (let [x 12345678901234567890] x)))
    (is (= 12345678901234567890N (if true 12345678901234567890 0)))
    (is (= 12345678901234567890N ((fn [] 12345678901234567890))))
    (is (= 12345678901234567890N past-def))
    (is (= 12345678901234567890N (past-defn)))
    (is (= "12345678901234567890" (past-arg 12345678901234567890))))
  (testing "a macro's argument, metadata"
    (is (= "12345678901234567890" (past-macro 12345678901234567890)))
    (is (= 12345678901234567890N (:n (meta (with-meta [] {:n 12345678901234567890}))))))
  (testing "case, as the test and as the value"
    (is (= :hit (case 12345678901234567890 12345678901234567890 :hit :miss)))
    (is (= :hit (case 12345678901234567890N 12345678901234567890 :hit :miss)))
    (is (= 12345678901234567890N (case 1 1 12345678901234567890 0)))))

(deftest in-arithmetic
  (is (= 9223372036854775809N (inc 9223372036854775808)))
  (is (= 12345678901234567891N (+ 1 12345678901234567890)))
  (is (= 24691357802469135780N (* 2 12345678901234567890))))

(deftest the-other-spellings
  (testing "the literals that were right before stay so: hex, octal, a radix, a ratio, a BigDecimal, an exponent"
    (is (= 18446744073709551615N 0xFFFFFFFFFFFFFFFF))
    (is (= -9223372036854775809N -0x8000000000000001))
    (is (= 18446744073709551615N 16rFFFFFFFFFFFFFFFF))
    (is (= 37778931862957161709567N 07777777777777777777777777))
    (is (= "1/3" (pr-str 1/3)))
    (is (= "12345678901234567890/7" (pr-str 12345678901234567890/7)))
    (is (= "123456789012345678901234567890M" (pr-str 123456789012345678901234567890M)))
    (is (= "1.0E20" (pr-str 1e20)))))
