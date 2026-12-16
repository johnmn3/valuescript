;; vs-test-timeout: 120
(ns clojure.l10-marker-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L10 C1 (numstr-01) — a namespace named `clojure.<anything>` that carries no `{:vs/lang true}` marker is a USER namespace and
;; compiles under the Clojure model: each of the reader's nine divergences answers Clojure's value
;; (the reader's numstr-01; VSv1 had ONE model for every namespace —
;; runtime.js:2678-2686, :3140-3147, core.js:1571-1577 @1b37d45e; the UP1 A1/A2 rulings define the user model).
;; Oracle: babashka 1.13.225 (the L10 plan R14).
;; Fails on a builder whose analyzer keys the model on the name prefix (R1/R3: 256 for the shift, 6 for the count, …);
;; passes on one whose analyzer reads the marker (docs/semantics.md "Which namespaces get the language's model").

(deftest c1-bit-shift-is-64-bit
  (is (= 1099511627776 (bit-shift-left 1 40))))

(deftest c1-bit-and-is-64-bit
  (is (= 4294967295 (bit-and 4294967295 4294967295))))

(deftest c1-division-is-a-ratio
  (is (= "1/3" (str (/ 1 3)))))

(deftest c1-count-is-chars
  (is (= 5 (count "héllo"))))

(deftest c1-subs-is-chars
  (is (= "él" (subs "héllo" 1 3))))

(deftest c1-equals-is-numbers-equal
  (is (false? (= 1 1.0))))

;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): the product wraps (2^64 is 0),
;; the wasm instruction's answer, and throws "long overflow" only under --long-overflow throw. Before: ArithmeticException
(deftest c1-multiply-overflow-by-mode
  (is (= (if (= :throw (vs.core/long-overflow-mode)) "long overflow" 0)
         (try (* 4294967296 4294967296) (catch ArithmeticException e (ex-message e))))))

(deftest c1-str-of-a-double
  (is (= "1.0" (str 1.0))))

(deftest c1-integer-pred-reads-the-class
  (is (false? (integer? 1.0))))
