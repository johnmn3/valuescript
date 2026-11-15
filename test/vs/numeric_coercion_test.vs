(ns numeric-coercion-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Numeric coercion regressions. An operand past i32 once trapped (`integer overflow`). In a user namespace the bit
;; ops are Clojure's, over 64-bit longs (UP1 A2 — the operator's 2026-10-04 ruling; each value below is Clojure's,
;; MEASURED with babashka); the language's own namespaces keep ClojureScript's 32-bit wrap (ToInt32, a shift count
;; mod 32), which the compiler's own SHA-256 and LEB128 code rely on.

(deftest bit-ops-on-wide-operands
  (is (= 127 (bit-and 4294967295 127)))
  (is (= 4294967295 (bit-and 4294967295 4294967295)))
  (is (= 0 (bit-and 2147483648 127)))
  (is (= 4294967297 (bit-or 4294967296 1)))
  (is (= 4294967294 (bit-xor 4294967295 1)))
  (is (= 2147483648 (bit-shift-right 4294967296 1)))
  (is (= 2147483648 (bit-shift-left 1 31)))
  (is (= 25769803776 (bit-shift-left 3 33)))
  (is (= 1099511627776 (bit-shift-left 1 40))))

;; an all-literal n-ary `*` of four or more operands wrapped at i32 (it was typed i32 whatever the product)
(deftest n-ary-multiply-literals
  (is (= 34359738368 (* 128 128 128 128 128)))
  (is (= 4294967296 (* 1024 1024 1024 4)))
  (is (= 60 (* 3 4 5)))
  (is (= 120 (* 1 2 3 4 5))))

;; `int` / `long` of a char — this leg's char is a one-character string — is its code point
(deftest int-of-char
  (let [s "AB"]
    (is (= 66 (int (nth s 1)))))
  (is (= 65 (int (first "AB"))))
  (is (= 66 (int \B)))
  (is (= 66 (int (.charAt "AB" 1))))
  (is (= 66 (long \B)))
  (is (= 3 (int 3.7)))
  (is (thrown? Exception (int "AB"))))
