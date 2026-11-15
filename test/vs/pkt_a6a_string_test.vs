(ns pkt-a6a-string-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.lang.String]
            [java.lang.StringBuilder]
            [java.lang.StringBuffer]
            [java.lang.Character]))

;; UP1 packet A6a — java.lang String / StringBuilder / StringBuffer / Character (vs/src/java/lang/*.vs) under the
;; contract test/up1-conformance/A6-CONTRACT.md, reached as the lowering will reach them: (.m s …) is
;; (i/invoke s "m" …), (StringBuilder. …) is i/construct. Expectations are the corpus rows' own (suites
;; `host-interop / proven string target`, `… StringBuilder target`, `string / scan parity`, `strings / nil
;; arguments`, `exceptions / host faults are throwables`, `charsets / malformed UTF-8`).

(defn thrown [f] (try [:returned (f)] (catch :default e [(i/class-name-of e) (ex-message e)])))
(defn cls [f] (try (f) :returned (catch :default e (i/class-name-of e))))

(deftest string-methods
  (is (= [5 true "AB" 99162322] [(i/invoke "hello" "length") (i/invoke "" "isEmpty") (i/invoke "ab" "toUpperCase")
                                 (i/invoke "hello" "hashCode")]))
  (is (= [1 "-b" true] [(i/invoke "a-b-c" "indexOf" 45) (i/invoke "a-b-c" "substring" 1 3) (i/invoke "a-b-c" "endsWith" "-c")]))
  (is (= [2 true "ABC" "abc" -1 5] [(i/invoke "banana" "indexOf" "na") (i/invoke "abc" "contains" "bc")
                                    (i/invoke "aBc" "toUpperCase") (i/invoke "ABC" "toLowerCase")
                                    (i/invoke "abc" "indexOf" "zz") (i/invoke "abcabc" "indexOf" "c" 3)]))
  (is (= [true false] [(i/invoke "abcd" "startsWith" "ab") (i/invoke "abcd" "endsWith" "ab")]))
  (is (= ["a b" "a" true] [(i/invoke "  a b  " "trim") (i/invoke " a " "strip") (i/invoke " " "isBlank")]))
  (is (= [-1 -2 1 true -1] [(i/invoke "abc" "compareTo" "abd") (i/invoke "a" "compareTo" "c") (i/invoke "abc" "compareTo" "ab")
                            (i/invoke "ABC" "equalsIgnoreCase" "abc") (i/invoke "abc" "compareToIgnoreCase" "ABD")]))
  (is (= [["a" "b" "" "c"] "a#b#c" "bbbbbb" "-a-b-c-" true "ababab"]
         [(i/invoke "a,b,,c,," "split" ",") (i/invoke "a1b22c" "replaceAll" "\\d+" "#") (i/invoke "aaa" "replace" "a" "bb")
          (i/invoke "abc" "replace" "" "-") (i/invoke "abc" "matches" "a.c") (i/invoke "ab" "repeat" 3)]))
  (testing "lengths and indices count UTF-16 units; case maps beyond ASCII"
    (is (= [5 "HÉLLO" "STRASSE" "école" \é "él"]          ;; charAt is a char (UP1 A1)
           [(i/invoke "héllo" "length") (i/invoke "héllo" "toUpperCase") (i/invoke "straße" "toUpperCase")
            (i/invoke "ÉCOLE" "toLowerCase") (i/invoke "héllo" "charAt" 1) (i/invoke "héllo" "substring" 1 3)]))))

(deftest string-faults
  (is (= ["java.lang.StringIndexOutOfBoundsException" "Index 10 out of bounds for length 3"] (thrown #(i/invoke "abc" "charAt" 10))))
  (is (= ["java.lang.StringIndexOutOfBoundsException" "begin 5, end 3, length 3"] (thrown #(i/invoke "abc" "substring" 5))))
  (is (= "java.lang.StringIndexOutOfBoundsException" (cls #(i/invoke "abc" "substring" 2 1))))
  (testing "String methods refuse a nil argument with NullPointerException, a wrong type with ClassCastException"
    (is (= ["java.lang.NullPointerException" "java.lang.NullPointerException" "java.lang.NullPointerException"
            "java.lang.NullPointerException" "java.lang.NullPointerException" "java.lang.NullPointerException"
            "java.lang.NullPointerException"]
           (mapv cls [#(i/invoke "abc" "indexOf" nil) #(i/invoke "a" "contains" nil) #(i/invoke "a" "replace" nil "b")
                      #(i/invoke "a" "startsWith" nil) #(i/invoke "a" "endsWith" nil) #(i/invoke "a" "lastIndexOf" nil)
                      #(i/invoke "a" "concat" nil)])))
    (is (= "java.lang.ClassCastException" (cls #(i/invoke "a" "concat" 1))))
    (is (= "java.lang.IllegalArgumentException" (cls #(i/invoke "a" "repeat" -1))))))

(deftest string-bytes
  (is (= [99 97 102 -61 -87] (vec (i/invoke "café" "getBytes"))))
  (is (= [-23] (vec (i/invoke "é" "getBytes" "ISO-8859-1"))))
  (is (= [-2 -1 0 97] (vec (i/invoke "a" "getBytes" "UTF-16"))))
  (is (= "java.io.UnsupportedEncodingException" (cls #(i/invoke "x" "getBytes" "NOT-A-CHARSET"))))
  (testing "the JDK's malformed UTF-8 replacement"
    (is (= [97 65533 65533 98] (mapv int (i/construct "java.lang.String" [97 -64 -81 98] "UTF-8"))))
    (is (= [97 65533 65533 65533 98] (mapv int (i/construct "java.lang.String" [97 -32 -128 -81 98] "UTF-8"))))
    (is (= [97 65533 65533 65533 65533 98] (mapv int (i/construct "java.lang.String" [97 -16 -128 -128 -81 98] "UTF-8"))))
    (is (= [97 65533 65533 65533 65533 98] (mapv int (i/construct "java.lang.String" [97 -12 -112 -128 -128 98] "UTF-8"))))
    (is (= [97 65533 98] (mapv int (i/construct "java.lang.String" [97 -19 -96 -128 98] "UTF-8"))))
    (is (= [97 65533] (mapv int (i/construct "java.lang.String" [97 -32 -96] "UTF-8"))))
    (is (= [65279 97] (mapv int (i/construct "java.lang.String" [-17 -69 -65 97] "UTF-8"))))
    (is (= [97 65533 65533 98] (mapv int (i/construct "java.lang.String" [97 -64 -81 98])))))
  (let [s (i/construct "java.lang.String" (i/invoke "café 日" "getBytes" "UTF-8") "UTF-8")]
    (is (= ["café 日" 6 true] [s (i/invoke s "length") (= s "café 日")]))))

(deftest string-statics
  (is (= ["null" "12" "a,b" "a-b-c"] [(java.lang.String/valueOf nil) (java.lang.String/valueOf 12)
                                      (java.lang.String/join "," ["a" "b"]) (java.lang.String/join "-" "a" "b" "c")]))
  (is (= -1 (java.lang.String/CASE_INSENSITIVE_ORDER "a" "B"))))

(deftest string-builder
  (let [sb (i/construct "java.lang.StringBuilder")]
    (i/invoke sb "append" "a")
    (i/invoke sb "append" "b")
    (is (= "ab" (i/invoke sb "toString"))))
  (let [sb (i/construct "java.lang.StringBuilder")]
    (i/invoke (i/invoke (i/invoke sb "append" "a") "append" 1) "append" \c)
    (is (= ["a1c" 3] [(i/invoke sb "toString") (i/invoke sb "length")])))
  (is (= "p-x" ((fn [b] (i/invoke b "append" "x") (i/invoke b "toString")) (i/construct "java.lang.StringBuilder" "p-"))))
  (is (= "java.lang.NullPointerException" (cls #(i/construct "java.lang.StringBuilder" nil))))
  (let [sb (i/construct "java.lang.StringBuilder" "hello")]
    (i/invoke sb "insert" 0 "<")
    (i/invoke sb "reverse")
    (i/invoke sb "setLength" 3)
    (is (= ["oll" \o] [(i/invoke sb "toString") (i/invoke sb "charAt" 0)]))
    (is (= "java.lang.StringIndexOutOfBoundsException" (cls #(i/invoke sb "charAt" 9))))
    (is (= "ll" (i/invoke (i/invoke sb "deleteCharAt" 0) "toString"))))
  (testing "two builders are never equal; StringBuffer shares the methods"
    (is (not= (i/construct "java.lang.StringBuilder") (i/construct "java.lang.StringBuilder")))
    (let [b (i/construct "java.lang.StringBuffer" "x")]
      (i/invoke b "append" nil)
      (is (= ["xnull" "java.lang.StringBuffer" true]
             [(i/invoke b "toString") (i/class-name-of b) (i/instance-of? "java.lang.CharSequence" b)])))))

(deftest character-statics
  (is (= [true true true false true true] [(java.lang.Character/isDigit "5") (java.lang.Character/isDigit 53)
                                           (java.lang.Character/isLetter "é") (java.lang.Character/isLetterOrDigit "_")
                                           (java.lang.Character/isWhitespace " ") (java.lang.Character/isUpperCase "A")]))
  ;; forDigit is a char (UP1 A1)
  (is (= ["A" 65 "É" 35 15 \b] [(java.lang.Character/toUpperCase "a") (java.lang.Character/toUpperCase 97)
                                      (java.lang.Character/toUpperCase "é") (java.lang.Character/getNumericValue "z")
                                      (java.lang.Character/digit "f" 16) (java.lang.Character/forDigit 11 16)]))
  (is (= [2 36 3] [java.lang.Character/MIN_RADIX java.lang.Character/MAX_RADIX (java.lang.Character/digit "٣" 10)])))
