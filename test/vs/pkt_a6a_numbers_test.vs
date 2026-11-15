(ns pkt-a6a-numbers-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.lang.Long]
            [java.lang.Integer]
            [java.lang.Short]
            [java.lang.Byte]
            [java.lang.Double]
            [java.lang.Float]))

;; UP1 packet A6a — the java.lang number classes (vs/src/java/lang/{Number,Long,Integer,Short,Byte,Double,Float}.vs)
;; under the contract test/up1-conformance/A6-CONTRACT.md: the JDK's grammar, ranges and NumberFormatException
;; messages, spelled fully qualified (the corpus's simple names lower to these once A6d's lowering lands).
;; The expectations are the corpus rows' own (suites `interop / java.lang integer parsing`, `… double parsing`,
;; `conformance / numbers / bits`).

(defn thrown
  "[class message] of what (f) raises, or [:returned v]"
  [f]
  (try [:returned (f)] (catch :default e [(i/class-name-of e) (ex-message e)])))

(deftest long-parsing
  (is (= 5 (java.lang.Long/parseLong "+5")))
  (is (= 0 (java.lang.Long/parseLong "-0")))
  (is (= 9223372036854775807 (java.lang.Long/parseLong "9223372036854775807")))
  (is (= -9223372036854775808 (java.lang.Long/parseLong "-9223372036854775808")))
  (is (= 255 (java.lang.Long/parseLong "ff" 16)))
  (is (= 1295 (java.lang.Long/parseLong "ZZ" 36)))
  (testing "the JDK's grammar: no exponent, point, radix prefix or whitespace"
    (is (= ["java.lang.NumberFormatException" "For input string: \"1e3\""] (thrown #(java.lang.Long/parseLong "1e3"))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Long/parseLong "5.0")))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Long/parseLong "#xff")))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Long/parseLong " 5")))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Long/parseLong "5 "))))))
  (testing "the range test is exact past 2^53"
    (is (= ["java.lang.NumberFormatException" "For input string: \"9223372036854775808\""]
           (thrown #(java.lang.Long/parseLong "9223372036854775808"))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Long/valueOf "9223372036854775808")))))
    (is (= ["java.lang.NumberFormatException" "For input string: \"8000000000000000\" under radix 16"]
           (thrown #(java.lang.Long/parseLong "8000000000000000" 16)))))
  (testing "radix and nil messages"
    (is (= ["java.lang.NumberFormatException" "For input string: \"zz\" under radix 16"] (thrown #(java.lang.Long/parseLong "zz" 16))))
    (is (= ["java.lang.NumberFormatException" "radix 1 less than Character.MIN_RADIX"] (thrown #(java.lang.Long/parseLong "5" 1))))
    (is (= ["java.lang.NumberFormatException" "radix 37 greater than Character.MAX_RADIX"] (thrown #(java.lang.Long/parseLong "5" 37))))
    (is (= ["java.lang.NumberFormatException" "Cannot parse null string: null"] (thrown #(java.lang.Long/parseLong nil))))
    (is (= ["java.lang.NumberFormatException" "For input string: \"\""] (thrown #(java.lang.Long/parseLong ""))))))

(deftest narrow-parsing
  (is (= 2147483647 (java.lang.Integer/parseInt "2147483647")))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Integer/parseInt "2147483648")))))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Integer/valueOf "2147483648")))))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Integer/parseInt "80000000" 16)))))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Integer/parseInt "#o17")))))
  (is (= 32767 (java.lang.Short/parseShort "32767")))
  (is (= -128 (java.lang.Byte/parseByte "-128")))
  (testing "Short and Byte name the value and radix past their range"
    (is (= ["java.lang.NumberFormatException" "Value out of range. Value:\"32768\" Radix:10"] (thrown #(java.lang.Short/parseShort "32768"))))
    (is (= ["java.lang.NumberFormatException" "Value out of range. Value:\"128\" Radix:10"] (thrown #(java.lang.Byte/parseByte "128"))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Byte/parseByte "-129")))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Byte/valueOf "128")))))))

(deftest decoding
  (is (= [31 31 31 15 10 0 -31 31]
         [(java.lang.Integer/decode "0x1f") (java.lang.Integer/decode "0X1F") (java.lang.Integer/decode "#1f")
          (java.lang.Integer/decode "017") (java.lang.Integer/decode "10") (java.lang.Integer/decode "0")
          (java.lang.Integer/decode "-0x1f") (java.lang.Integer/decode "+0x1f")]))
  (is (= 9223372036854775807 (java.lang.Long/decode "0x7fffffffffffffff")))
  (is (= -9223372036854775808 (java.lang.Long/decode "-0x8000000000000000")))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Long/decode "0x8000000000000000")))))
  (is (= 32767 (java.lang.Short/decode "#7fff")))
  (is (= ["java.lang.NumberFormatException" "Value 128 out of range from input 0x80"] (thrown #(java.lang.Byte/decode "0x80"))))
  (is (= ["java.lang.NumberFormatException" "For input string: \"8\" under radix 8"] (thrown #(java.lang.Integer/decode "08"))))
  (is (= ["java.lang.NumberFormatException" "Zero length string"] (thrown #(java.lang.Integer/decode ""))))
  (is (= ["java.lang.NumberFormatException" "Sign character in wrong position"] (thrown #(java.lang.Integer/decode "-+1"))))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Integer/decode " 5"))))))

(deftest rendering-and-statics
  (is (= "-1152921504606846976" (java.lang.Long/toString -1152921504606846976)))
  (is (= "-9223372036854775808" (java.lang.Long/toString java.lang.Long/MIN_VALUE)))
  (is (= ["ff" "ffffffffffffffff" "ffffffff" "101" "-ff"]
         [(java.lang.Long/toString 255 16) (java.lang.Long/toHexString -1) (java.lang.Integer/toHexString -1)
          (java.lang.Long/toBinaryString 5) (java.lang.Integer/toString -255 16)]))
  (is (= [0 5 1] [(java.lang.Long/hashCode -1) (java.lang.Long/hashCode 5) (java.lang.Long/hashCode 4294967296)]))
  (is (= [-2147483648 2147483647 -32768 127] [java.lang.Integer/MIN_VALUE java.lang.Integer/MAX_VALUE
                                               java.lang.Short/MIN_VALUE java.lang.Byte/MAX_VALUE]))
  (testing "the number instance methods"
    (is (= [-1294967296 44 -1 "5" true] [(i/invoke 3000000000 "intValue") (i/invoke 300 "byteValue")
                                           (i/invoke 5 "compareTo" 7) (i/invoke 5 "toString")
                                           (float? (i/invoke 5 "doubleValue"))]))
    (is (= [1 -1 0 "2.5"] [(i/invoke 1.5 "intValue") (i/invoke -1.5 "longValue") (i/invoke ##NaN "longValue")
                           (i/invoke 2.5 "toString")])))
  (testing "constructors"
    (is (= 42 (i/construct "java.lang.Long" "42")))
    (is (= "java.lang.NumberFormatException" (first (thrown #(i/construct "java.lang.Long" "9223372036854775808")))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(i/construct "java.lang.Integer" "2147483648")))))
    (is (= "java.lang.NumberFormatException" (first (thrown #(i/construct "java.lang.Double" "#xff")))))))

(deftest double-parsing
  (is (= [31.0 3.0 -31.0 1.5 1.5 1.5] [(java.lang.Double/parseDouble "0x1fp0") (java.lang.Double/parseDouble "0x1.8p1")
                                       (java.lang.Double/parseDouble "-0x1fp0") (java.lang.Double/parseDouble " 1.5 ")
                                       (java.lang.Double/parseDouble "1.5d") (java.lang.Double/parseDouble "1.5f")]))
  (is (= ##Inf (java.lang.Double/parseDouble "1e400")))
  (is (= ["java.lang.NumberFormatException" "For input string: \"#xff\""] (thrown #(java.lang.Double/parseDouble "#xff"))))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Double/parseDouble "1/2")))))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Double/valueOf "#xff")))))
  (is (= "java.lang.NumberFormatException" (first (thrown #(java.lang.Float/parseFloat "#xff")))))
  (is (= ["java.lang.NumberFormatException" "empty String"] (thrown #(java.lang.Double/parseDouble "  "))))
  (is (= "java.lang.NullPointerException" (first (thrown #(java.lang.Double/parseDouble nil))))))

(deftest double-rendering
  (is (= ["1.0" "-0.0" "0.1" "1.0E7" "0.001" "1.0E-4" "123456.789" "1.0E21" "4.9E-324" "1.7976931348623157E308"]
         (mapv java.lang.Double/toString [1.0 -0.0 0.1 1e7 1e-3 1e-4 123456.789 1e21 4.9E-324 1.7976931348623157E308])))
  (is (= ["1.0" "0.1" "1.4E-45" "3.4028235E38" "1.6777216E7"]
         (mapv java.lang.Float/toString [1.0 0.1 1.4E-45 3.4028234663852886E38 16777217.0]))))

(deftest bits
  (is (= [4607182418800017408 -4616189618054758400 0 -9223372036854775808 4609434218613702656 4591870180066957722
          9218868437227405312 -4503599627370496 9221120237041090560 1 9218868437227405311 -9223321436291448980]
         (mapv (fn [x] (java.lang.Double/doubleToLongBits x))
               [1.0 -1.0 0.0 -0.0 1.5 0.1 ##Inf ##-Inf ##NaN 4.9E-324 1.7976931348623157E308 -2.5E-310])))
  (is (= ["0.0" "4.9E-324" "-0.0" "1.0" "-1.0" "Infinity" "-Infinity"]
         (mapv (fn [x] (java.lang.Double/toString (java.lang.Double/longBitsToDouble x)))
               [0 1 -9223372036854775808 4607182418800017408 -4616189618054758400 9218868437227405312 -4503599627370496])))
  (is (true? (java.lang.Double/isNaN (java.lang.Double/longBitsToDouble 9221120237041090560))))
  (is (= [1065353216 -1082130432 0 -2147483648 1036831949 2139095039 2139095039 1 0 0 2143289344 1266679808 1266679810]
         (mapv (fn [x] (java.lang.Float/floatToIntBits x))
               [1.0 -1.0 0.0 -0.0 0.1 3.4028234663852886E38 3.4028234E38 1.4E-45 7.0E-46 1.0E-46 ##NaN 16777217.0 16777219.0])))
  (is (= ["Value out of range for float: 1.0E39" "Value out of range for float: Infinity"]
         (mapv (fn [x] (try (java.lang.Float/floatToIntBits x) (catch :default e (ex-message e)))) [1.0E39 ##Inf])))
  (is (= [0.0 1.401298464324817E-45 1.0 -1.0 0.10000000149011612 3.4028234663852886E38 1.1754943508222875E-38]
         (mapv (fn [x] (java.lang.Float/intBitsToFloat x)) [0 1 1065353216 -1082130432 1036831949 2139095039 8388608])))
  (is (= [1 1 0 1072693248 -1507852285]
         [(java.lang.Double/compare 0.0 -0.0) (java.lang.Double/compare ##NaN 1.0) (java.lang.Double/compare ##NaN ##NaN)
          (java.lang.Double/hashCode 1.0) (java.lang.Double/hashCode 0.1)])))

(deftest float-collapses-into-double
  (is (true? (i/instance-of? "java.lang.Float" 1.5)))
  (is (false? (i/instance-of? "java.lang.Float" 1))))
