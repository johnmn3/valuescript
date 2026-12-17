;; vs-test-timeout: 180
;; gaps: TS-UN.2
(ns un-cljs-numbers-test
  "Unit N of docs/type-system/PLAN.md (docs/type-system/UN-one-number-system.md §3 N.4.1, the ledger's N.4 entry): the
   JavaScript answers of vs.cljs, the CLJS interop runtime, once it left the language-namespace marker. Under the
   marker a double printed as JavaScript prints it, `=` crossed categories and a word was 32 bits wide, so these
   answers came free. In a user namespace each is spelled out, and each row pins the JavaScript answer
   (ECMA-262; node 22 for the printed ones):
   - num->str is Number::toString. 5.0 prints 5, 1e21 prints 1e+21, 1.5e-7 prints 1.5e-7. Before, to-str and js/Number
     printed through (str x), which in a user namespace writes 5.0.
   - js-truthy? reads 0.0 and -0.0 as false. (= 0.0 0) is false in a user namespace.
   - ushr and bit-not32 take ToUint32, so NaN and the infinities are 0. Before, -uint32 answered NaN for NaN.
   - the parsers keep their unit: js-trim, parse-int and parse-float scan with .charCodeAt, which answers bytes in every
     namespace, so their counts and cuts are vs.core/byte-count and byte-subs.
   - vs.cljs.string's index-of counts chars: JavaScript's UTF-16 index for BMP text.
   Red until L1's pair: the byte functions are N.1 vocabulary."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cljs :as j]
            [vs.cljs.string :as cs]))

(deftest number-to-string-is-javascripts
  (doseq [[x want] [[5.0 "5"] [42 "42"] [-2.5 "-2.5"] [0.1 "0.1"] [123.456 "123.456"] [0.001 "0.001"]
                    [1e-6 "0.000001"] [1e-7 "1e-7"] [1.5e-7 "1.5e-7"] [12345678.5 "12345678.5"]
                    [1e20 "100000000000000000000"] [1e21 "1e+21"] [-1.5e22 "-1.5e+22"]
                    [0.0 "0"] [-0.0 "0"] [##NaN "NaN"] [##Inf "Infinity"] [##-Inf "-Infinity"]]]
    (is (= want (j/num->str x)) (str x)))
  (testing "ToString of a number and of an array of numbers go through it"
    (is (= "5" (j/to-str 5.0)))
    (is (= "1,2.5,3" (j/to-str [1 2.5 3.0])))))

(deftest zero-is-falsy-in-both-categories
  (is (= [false false false false true true] (mapv j/js-truthy? [0 0.0 -0.0 ##NaN 1.5 -1]))))

(deftest the-32-bit-word-ops-take-touint32
  (is (= 4294967295 (j/ushr -1 0)))
  (is (= 2 (j/ushr 5.0 1)))
  (is (= [0 0 0] [(j/ushr ##NaN 0) (j/ushr ##Inf 1) (j/ushr ##-Inf 0)]))
  (is (= 1661992960 (j/ushr 1e20 0)) "1e20 mod 2^32")
  (is (= -1 (j/bit-not32 ##NaN)))
  (is (= 0 (j/bit-not32 4294967295))))

(deftest the-parsers-read-bytes-consistently
  (is (= "é" (j/js-trim "  é  " true true)))
  (is (= 255 (j/parse-int "  ff" 16)))
  (is (= 1.5 (j/parse-float "  1.5é")))
  (is (= 3.5 (j/parse-float "+3.5abc")))
  (is (= 12 (j/to-number " 12 ")))
  (is (j/nan? (j/to-number "1é"))))

(deftest cljs-string-index-of-counts-chars
  (is (= 2 (cs/index-of "héllo" "l")))
  (is (= 3 (cs/last-index-of "héllo" "l")))
  (is (= "É" (subs "Émile" 0 1))))
