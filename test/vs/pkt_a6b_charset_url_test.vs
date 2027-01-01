(ns pkt-a6b-charset-url-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.nio.charset.Charset :as cs]
            [java.net.URLEncoder]
            [java.net.URLDecoder]))
;; UP1 A2: a user namespace's `byte` is Clojure's checked cast; the one-byte string of vs/docs/abi.md §Bytes is
;; `vs.core/byte` (MEASURED on chain s6: (byte 233) threw "Value out of range for byte: 233")

;; UP1 packet A6b — the shared charset codec (java.nio.charset.Charset) and java.net.URLEncoder / URLDecoder.
;; The corpus rows charsets / named encodings c5853-c5857 and c5871 are the first deftest's expectations.

(defn- class-thrown [f] (try (f) :no-throw (catch :default e (i/class-name-of e))))

(deftest url-codec-rows
  (testing "URL encode honors the charset (c5853)"
    (is (= ["%E3%81%84" "%82%A2" "%A4%A4"]
           [(java.net.URLEncoder/encode "い" "UTF-8") (java.net.URLEncoder/encode "い" "Shift_JIS")
            (java.net.URLEncoder/encode "い" "EUC-JP")])))
  (testing "URL decode honors the charset (c5854)"
    (is (= ["い" "い"]
           [(java.net.URLDecoder/decode "%82%A2" "Shift_JIS") (java.net.URLDecoder/decode "%E3%81%84" "UTF-8")])))
  (testing "one escaped run is one conversion: UTF-16 writes its BOM per run (c5855, c5856)"
    (is (= "foo%FE%FF%00%2Fbar" (java.net.URLEncoder/encode "foo/bar" "UTF-16")))
    (is (= "foo/bar" (java.net.URLDecoder/decode "foo%FE%FF%00%2Fbar" "UTF-16"))))
  (testing "the UTF-8 round trip (c5857)"
    (is (= ["h%C3%A9llo+w%C3%B6rld%21" "a b/c"]
           [(java.net.URLEncoder/encode "héllo wörld!" "UTF-8")
            (java.net.URLDecoder/decode "a+b%2Fc" "UTF-8")])))
  (testing "an unknown or illegal charset name is UnsupportedEncodingException naming it (c5871's URL half)"
    (is (= "java.io.UnsupportedEncodingException"
           (class-thrown (fn [] (java.net.URLEncoder/encode "x" "NOT-A-CHARSET")))))
    (is (= "java.io.UnsupportedEncodingException"
           (class-thrown (fn [] (java.net.URLDecoder/decode "x" "NOT-A-CHARSET")))))
    (is (= "bad name" (try (java.net.URLEncoder/encode "x" "bad name") (catch :default e (ex-message e)))))
    (is (= true (i/instance-of? "java.io.IOException"
                                (try (java.net.URLDecoder/decode "x" "nope") (catch :default e e)))))))

(deftest url-decoder-faults
  (testing "the JDK's IllegalArgumentException messages"
    (is (= "URLDecoder: Illegal hex characters in escape (%) pattern - Error at index 0 in: \"zz\""
           (try (java.net.URLDecoder/decode "%zz" "UTF-8") (catch :default e (ex-message e)))))
    (is (= "URLDecoder: Illegal hex characters in escape (%) pattern - Error at index 1 in: \"4g\""
           (try (java.net.URLDecoder/decode "%4g" "UTF-8") (catch :default e (ex-message e)))))
    (is (= "URLDecoder: Illegal hex characters in escape (%) pattern - negative value"
           (try (java.net.URLDecoder/decode "%-1" "UTF-8") (catch :default e (ex-message e)))))
    (is (= "URLDecoder: Incomplete trailing escape (%) pattern"
           (try (java.net.URLDecoder/decode "a%4" "UTF-8") (catch :default e (ex-message e)))))
    (is (= "java.lang.IllegalArgumentException" (class-thrown (fn [] (java.net.URLDecoder/decode "%" "UTF-8"))))))
  (testing "an empty charset name"
    (is (= "URLDecoder: empty string enc parameter"
           (try (java.net.URLDecoder/decode "x" "") (catch :default e (ex-message e))))))
  (testing "plain text and the one-argument forms"
    (is (= "abc.-*_" (java.net.URLEncoder/encode "abc.-*_")))
    (is (= "a b" (java.net.URLDecoder/decode "a+b")))
    (is (= "%2B" (java.net.URLEncoder/encode "+" "UTF-8")))))

(deftest utf8-malformed-input
  ;; the JDK's REPLACE sizes (sun.nio.cs.UTF_8): the charsets / malformed UTF-8 rows c5872-c5879's bytes
  (let [d (fn [xs] (mapv int (cs/-decode "UTF-8" (apply bytes (map vs.core/byte xs)))))]
    (is (= [97 65533 65533 98] (d [97 -64 -81 98])))                 ;; overlong two-byte: two replacements
    (is (= [97 65533 65533 65533 98] (d [97 -32 -128 -81 98])))      ;; overlong three-byte: three
    (is (= [97 65533 65533 65533 65533 98] (d [97 -16 -128 -128 -81 98])))
    (is (= [97 65533 65533 65533 65533 98] (d [97 -12 -112 -128 -128 98])))  ;; past U+10FFFF
    (is (= [97 65533 98] (d [97 -19 -96 -128 98])))                  ;; an encoded surrogate: one for all three
    (is (= [97 65533] (d [97 -32 -96])))                             ;; incomplete at the end: one
    (is (= [65279 97] (d [-17 -69 -65 97])))                         ;; a BOM is a character, kept
    ;; U+1F600 is two chars, its surrogates: a char is a UTF-16 unit (docs/semantics.md "Strings: three index units";
    ;; docs/binary-native.md §3.1, B1, which took the place of UP1 A1's code points, 128512 here)
    (is (= [104 233 12356 55357 56832] (d [104 -61 -87 -29 -127 -124 -16 -97 -104 -128])))))

(deftest streaming-decode
  (testing "unless at end of input, an incomplete character is left for the next bytes"
    (let [bs (apply bytes (map vs.core/byte [97 -61]))]
      (is (= ["a" 1] (cs/-decode-part "UTF-8" bs false)))
      (is (= ["a�" 2] (cs/-decode-part "UTF-8" bs true))))))

(deftest charsets
  (testing "names: any alias, any case; the canonical name"
    (is (= "UTF-8" (i/invoke (cs/forName "utf8") "name")))
    (is (= "ISO-8859-1" (str (i/invoke (cs/forName "Latin1") "toString"))))
    (is (= "java.nio.charset.UnsupportedCharsetException" (class-thrown (fn [] (cs/forName "x-nope")))))
    (is (= "java.nio.charset.IllegalCharsetNameException" (class-thrown (fn [] (cs/forName "a b")))))
    (is (= true (i/instance-of? "java.lang.IllegalArgumentException" (try (cs/forName "x-nope") (catch :default e e)))))
    (is (= true (cs/isSupported "SJIS")))
    (is (= false (cs/isSupported "x-nope")))
    (is (= "UTF-8" (i/invoke (cs/defaultCharset) "name"))))
  (testing "byte charsets: windows-1252, ISO-8859-1, US-ASCII (unmappable -> ?)"
    (is (= [233] (mapv (fn [k] (.charCodeAt (cs/-encode "windows-1252" "é") k)) [0])))
    (is (= "é" (cs/-decode "windows-1252" (vs.core/byte 233))))
    (is (= "€" (cs/-decode "windows-1252" (vs.core/byte 128))))
    (is (= "�" (cs/-decode "windows-1252" (vs.core/byte 129))))
    (is (= "a?" (cs/-encode "US-ASCII" "aé")))
    (is (= "�" (cs/-decode "US-ASCII" (vs.core/byte 200)))))
  (testing "UTF-16 and UTF-32"
    (is (= "é😀" (cs/-decode "UTF-16LE" (cs/-encode "UTF-16LE" "é😀"))))
    (is (= 4 (.-length (cs/-encode "UTF-16BE" "ab"))))          ;; its bytes (count reads chars, UP1 A1)
    (is (= "ab" (cs/-decode "UTF-32" (cs/-encode "UTF-32" "ab")))))
  (testing "ISO-2022-JP shifts to JIS X 0208 and back (the charsets / named encodings rows' bytes)"
    (is (= [27 36 66 36 36 27 40 66]
           (let [b (cs/-encode "ISO-2022-JP" "い")] (mapv (fn [k] (.charCodeAt b k)) (range (.-length b))))))
    (is (= [97 27 36 66 36 36 27 40 66 98]
           (let [b (cs/-encode "ISO-2022-JP" "aいb")] (mapv (fn [k] (.charCodeAt b k)) (range (.-length b))))))
    (is (= "aいb" (cs/-decode "ISO-2022-JP" (cs/-encode "ISO-2022-JP" "aいb"))))))
