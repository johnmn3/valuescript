(ns pkt-c1-format-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet C1 — clojure.core/format and printf (core.vs, the FORMAT section): java.util.Formatter, as Clojure's
;; format calls it, (String/format fmt (to-array args)). Every expectation is JVM Clojure 1.12's (the JDK's Formatter);
;; a %t of a millisecond count reads it in the default time zone — UTC on this leg. Before (MEASURED on the committed
;; builder at 5afa68c92): every (format …) tripped `RUN-TRIP … format`.

(deftest format-general
  (is (= "5-x" (format "%d-%s" 5 "x")))
  (is (= "hello world 42 :k [1 2]" (format "%s %s %d %s %s" "hello" 'world 42 :k [1 2])))
  (is (= ["abc" "" "%" "\n" "    %" "%    |"] [(format "abc") (format "") (format "%%") (format "%n") (format "%5%") (format "%-5%|")]))
  (is (= ["false" "tr" "true"] [(format "%b" nil) (format "%.2b" true) (format "%b" 0)]))
  (is (= ["abc" "" "     abc|" "abc     |" "nul" "ABC"]
         [(format "%.3s" "abcdef") (format "%.0s" "abcdef") (format "%8.3s|" "abcdef") (format "%-8.3s|" "abcdef")
          (format "%.3s" nil) (format "%.3S" "abcdef")]))
  (is (= "1 2 3 4 5 6 7 8 9 10 11" (format "%s %s %s %s %s %s %s %s %s %s %s" 1 2 3 4 5 6 7 8 9 10 11))))

(deftest format-hash-and-char
  (is (= ["17862" "5e918d2" "394E80" "null" "e9" "     17862|" "17"]
         [(format "%h" "abc") (format "%h" "hello") (format "%H" "zzzz") (format "%h" nil) (format "%h" 233)
          (format "%10h|" "abc") (format "%.2h" "abc")]))
  (is (= ["a" "A" "a" "null"] [(format "%c" \a) (format "%C" \a) (format "%c" (int 97)) (format "%c" nil)]))
  ;; a number's hashCode by its class (UP1 A2): a Long's 64 bits exactly (past 2^53 too); a BigInt inside the long range
  ;; a Long's, past it BigInteger's; a ratio its numerator's xor its denominator's; a BigDecimal 31 · its unscaled
  ;; value's + its scale — MEASURED on JVM Clojure 1.12.0
  (is (= ["df8e241b" "df8e241a" "5" "4" "722ca679" "8dd35987" "80000000" "7fffffff"]
         [(format "%h" 3000000000000000001) (format "%h" -3000000000000000001) (format "%h" 5N) (format "%h" -5N)
          (format "%h" 123456789012345678901234567890N) (format "%h" -123456789012345678901234567890N)
          (format "%h" 9223372036854775808N) (format "%h" -9223372036854775809N)]))
  (is (= ["3" "fffffff9" "a7bbd358" "1d2" "122c" "fffffcfa" "26" "2692f9d1"]
         [(format "%h" 1/2) (format "%h" -3/4) (format "%h" (/ 123456789012345678901N 2)) (format "%h" 1.5M) (format "%h" 1.50M)
          (format "%h" -2.5M) (format "%h" 0.0000001M) (format "%h" 12345678901234567890.123M)])))

(deftest format-integral
  (is (= ["ff" "00ff" "00FF" "deadbeef"] [(format "%x" 255) (format "%04x" 255) (format "%04X" 255) (format "%x" 3735928559)]))
  ;; a Long's 64 bits; a BigInt refused — the JDK formats a BigInteger, and clojure.lang.BigInt is none
  (is (= ["ffffffffffffffff" "1777777777777777777777"] [(format "%x" -1) (format "%o" -1)]))
  ;; past 2^53 every bit (UP1 A2: a Long is exact) — MEASURED on JVM Clojure 1.12.0
  (is (= ["29a2241af62c0001" "246421101536613000001" "d65ddbe509d3ffff" "20000000000001"]
         [(format "%x" 3000000000000000001) (format "%o" 3000000000000000001) (format "%x" -3000000000000000001)
          (format "%X" 9007199254740993)]))
  (is (= ["x != clojure.lang.BigInt" "d != clojure.lang.BigInt" "c != clojure.lang.BigInt"]
         (mapv (fn [[s n]] (try (format s n) (catch java.util.IllegalFormatConversionException e (ex-message e)) (catch Throwable _ :other)))
               [["%x" -1180591620717411303424N] ["%d" 5N] ["%c" 97N]])))
  (is (= ["+5" "-5" " 5" "-0000042" "1,234,567"]
         [(format "%+d" 5) (format "%+d" -5) (format "% d" 5) (format "%08d" -42) (format "%,d" 1234567)]))
  (is (= ["0xff" "0XFF" "010" "00" "0x000000ff" "0xff      |"]
         [(format "%#x" 255) (format "%#X" 255) (format "%#o" 8) (format "%#o" 0) (format "%#010x" 255) (format "%-#10x|" 255)]))
  (is (= ["null" "null"] [(format "%d" nil) (format "%x" nil)])))

(deftest format-floating
  (is (= ["5.000000e+00" "5.00000" "1.23e+04" "1.23400e-05" "1.23e+03" "12.21"]
         [(format "%e" 5.0) (format "%g" 5.0) (format "%.2e" 12345.678) (format "%g" 0.00001234) (format "%.3g" 1234.5)
          (format "%.4g" 12.21)]))
  ;; FormattedFloatingDecimal: the shortest decimal digits of the double, rounded half up
  (is (= ["3e+00" "1.3e+00" "1.01e+00" "1.000e+01"] [(format "%.0e" 2.5) (format "%.1e" 1.25) (format "%.2e" 1.005) (format "%.3e" 9.9995)]))
  (is (= ["0.3" "1.01" "3" "2.001" "1" "0.1" "0.0" "10.0" "3.14"]
         [(format "%.1f" 0.25) (format "%.2f" 1.005) (format "%.0f" 2.5) (format "%.3f" 2.0005) (format "%.0f" 0.5)
          (format "%.1f" 0.05) (format "%.1f" 0.04) (format "%.1f" 9.96) (format "%.2f" 3.14159)]))
  (is (= ["0.10000000000000000000" "100000000000000000000.000000" "0.00"]
         [(format "%.20f" 0.1) (format "%f" 1e20) (format "%.2f" 1e-10)]))
  (is (= ["10.0000" "0.0010" "0.00000"] [(format "%g" 9.999995) (format "%.2g" 0.000999) (format "%g" 0.0)]))
  (is (= ["1.797693e+308" "1.000000e-320" "-0.000000e+00"]
         [(format "%e" 1.7976931348623157e308) (format "%e" 1e-320) (format "%e" -0.0)]))
  (is (= ["NaN" "Infinity" "-Infinity" "+Infinity" "       NaN"]
         [(format "%f" ##NaN) (format "%e" ##Inf) (format "%.1f" ##-Inf) (format "%+e" ##Inf) (format "%010e" ##NaN)]))
  (is (= ["-0003.00" "-0003.00e+00" "(1.000000e+00)" "1,234.50" "1,234,567.000" "1E+06"]
         [(format "%08.2f" -3.0) (format "%012.2e" -3.0) (format "%(e" -1.0) (format "%,.2f" 1234.5)
          (format "%,.10g" 1234567.0) (format "%,.1G" 1000000.0)])))

(deftest format-hex-floating
  (is (= ["0x1.0p0" "0x0.0p0" "-0x0.0p0" "0x1.ffp7" "0X1.FFP7" "0x1.999999999999ap-4"]
         [(format "%a" 1.0) (format "%a" 0.0) (format "%a" -0.0) (format "%a" 255.5) (format "%A" 255.5) (format "%a" 0.1)]))
  (is (= ["0x0.0000000000001p-1022" "0x1.fffffffffffffp1023"] [(format "%a" 4.9E-324) (format "%a" 1.7976931348623157E308)]))
  ;; a precision rounds the hex digits half even
  (is (= ["0x1.00p0" "0x1.0p0" "0x1.2p0" "0x1.0p1" "0x1.0p-1074" "0x1.ap-4"]
         [(format "%.2a" 1.0) (format "%.1a" 1.03125) (format "%.1a" 1.09375) (format "%.1a" 1.9999) (format "%.1a" 4.9E-324)
          (format "%.0a" 0.1)]))
  (is (= ["+0x1.0p0" " 0x1.0p0" "0x01.0p0" "+0x1.4p2"] [(format "%+a" 1.0) (format "% a" 1.0) (format "%08a" 1.0) (format "%+a" 5.0)])))

(deftest format-argument-index
  (is (= ["x x" "b a" "a a" "a a" "b b" "ten"]
         [(format "%1$s %1$s" "x") (format "%2$s %1$s" "a" "b") (format "%s %1$s" "a" "b") (format "%s %<s" "a")
          (format "%2$s %<s" "a" "b") (format "%10$s" 1 2 3 4 5 6 7 8 9 "ten")]))
  (is (= "abc     |" (format "%1$-8.3s|" "abcdef"))))

(deftest format-refusals-by-class
  (is (= :ifce (try (format "%d" "x") (catch java.util.IllegalFormatConversionException _ :ifce))))
  (is (= :ifce (try (format "%d" 3.7) (catch java.util.IllegalFormatConversionException _ :ifce))))
  (is (= :ufce (try (format "%q" 1) (catch java.util.UnknownFormatConversionException _ :ufce))))
  (is (= :ufce (try (format "abc%") (catch java.util.UnknownFormatConversionException _ :ufce))))
  (is (= :mfae (try (format "%s") (catch java.util.MissingFormatArgumentException _ :mfae))))
  (is (= :mfae (try (format "%<s" "a") (catch java.util.MissingFormatArgumentException _ :mfae))))
  (is (= :ifpe (try (format "%.2d" 5) (catch java.util.IllegalFormatPrecisionException _ :ifpe))))
  (is (= :iffe (try (format "%-08d" 5) (catch java.util.IllegalFormatFlagsException _ :iffe))))
  (is (= :mfwe (try (format "%-d" 5) (catch java.util.MissingFormatWidthException _ :mfwe))))
  (is (= :dffe (try (format "%--5d" 5) (catch java.util.DuplicateFormatFlagsException _ :dffe))))
  (is (= :ffcme (try (format "%#d" 5) (catch java.util.FormatFlagsConversionMismatchException _ :ffcme))))
  (is (= :ifwe (try (format "a%5nb") (catch java.util.IllegalFormatWidthException _ :ifwe))))
  ;; the family: each is an IllegalFormatException, so an IllegalArgumentException; the whole format string is checked
  ;; before any argument is read
  (is (= :ife (try (format "%d" "x") (catch java.util.IllegalFormatException _ :ife))))
  (is (= :iae (try (format "%s %q" 1 2) (catch IllegalArgumentException _ :iae))))
  (is (= "Conversion = 'q'" (try (format "%q" 1) (catch IllegalArgumentException e (ex-message e))))))

(deftest format-dates-of-millis
  (is (= "2009-02-13 23:31:30" (format "%1$tF %1$tT" 1234567890123)))
  (is (= "1970-01-01 00:00:00.000 Thu" (format "%1$tF %1$tT.%1$tL %1$ta" 0)))
  (is (= "1969-12-31 23:59:59" (format "%1$tF %1$tT" -1000)))
  (is (= "2000-03-01 061" (format "%1$tF %1$tj" 951868800000)))
  (is (= "null" (format "%tF" nil)))
  (is (= :ifce (try (format "%tF" "x") (catch java.util.IllegalFormatConversionException _ :ifce)))))

(deftest printf-answers-nil
  (is (nil? (printf "%s" ""))))

;; a subnormal's digits are Double.toString's (row c1948): JDK 21's Formatter rounds DoubleToDecimal's decimal
;; (FormattedFPDecimal), and where ONE digit already rounds back to the double it takes the nearest decimal of one
;; or two — 4.9E-324, not 5E-324 — which differs from the shortest digits only for t x 2^-1074, t <= 20
(deftest format-subnormal-digits
  (is (= ["4.90e-324" "9.90e-324" "9.90e-323" "2.50e-322" "1.00e-310" "1.50e+00"]
         (mapv #(format "%.2e" %) [4.9E-324 9.9E-324 1.0E-322 2.5E-322 1.0E-310 1.5])))
  (is (= ["4.9e-324" "5e-324" "4.90000000000000000000e-324" "4.9e-323" "5.9e-323" "2.0e-323" "1.5e-323"]
         [(format "%.1e" 4.9E-324) (format "%.0e" 4.9E-324) (format "%.20e" 4.9E-324) (format "%.1e" 4.9E-323)
          (format "%.1e" 5.9E-323) (format "%.1e" 2.0E-323) (format "%.1e" 1.5E-323)]))
  (is (= ["4.90000e-324" "9.9e-323" "0.0000000000" "1.04e-322" "0000049" "-9.900e-324" "+9.9e-323" "4.900000E-324"]
         [(format "%g" 4.9E-324) (format "%.2g" 9.9E-323) (format "%.10f" 4.9E-324) (format "%.2e" 1.04E-322)
          (subs (format "%.325f" 4.9E-324) 320) (format "%.3e" -9.9E-324) (format "%+.1e" 9.9E-323) (format "%E" 4.9E-324)]))
  (is (= ["4.9e-324" "9.9e-324" "1.5e-323" "2.0e-323" "2.5e-323" "3.0e-323" "3.5e-323" "4.0e-323" "4.4e-323" "4.9e-323"
          "5.4e-323" "5.9e-323" "6.4e-323" "6.9e-323" "7.4e-323" "7.9e-323" "8.4e-323" "8.9e-323" "9.4e-323" "9.9e-323"
          "1.0e-322"]
         (mapv #(format "%.1e" (* % 4.9E-324)) (range 1 22)))))
