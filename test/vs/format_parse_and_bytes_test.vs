(ns format-parse-and-bytes-test
  "What format answers and raises by the shape of its specifier, and what crosses String <-> bytes at the sizes where a
   piece ends. The bar for docs/drafts/format-parse and docs/drafts/charset."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest specifiers
  (doseq [[want & call] [["00001234|r12   |   1234.57|beef" "%08d|%-6s|%10.2f|%x" 1234 "r12" 1234.567 48879]
                         ["-0000005" "%08d" -5] ["(5)" "%(d" -5] ["+5  6" "%+d % d" 5 6] ["1,234,567" "%,d" 1234567]
                         ["9223372036854775807" "%d" Long/MAX_VALUE]
                         ["9007199254740993" "%d" 9007199254740993]
                         ["b a" "%2$s %1$s" "a" "b"] ["a a" "%s %<s" "a"] ["%" "%%"] ["    %|" "%5%|"] ["\n" "%n"]
                         ["0xff" "%#x" 255] ["10" "%o" 8] ["ABC" "%S" "abc"] ["abc|" "%.3s|" "abcdef"] ["é5" "é%d" 5]
                         ["é😀5€" "é😀%d€" 5]]]
    (is (= want (apply format call)))))

(deftest widths-past-every-piece-of-padding
  (doseq [w [2 31 32 33 34 63 64 65 66 70 129 1000]]
    (is (= (str (apply str (repeat (dec w) " ")) "7") (format (str "%" w "d") 7)))
    (is (= (str "7" (apply str (repeat (dec w) " ")) "|") (format (str "%-" w "d|") 7)))
    (is (= (str (apply str (repeat (dec w) "0")) "7") (format (str "%0" w "d") 7)))
    (is (= (str "0.5" (apply str (repeat (dec w) "0"))) (format (str "%." w "f") 0.5)))))

(deftest what-a-bad-specifier-raises
  (doseq [[cls & call] [["java.util.UnknownFormatConversionException" "%"] ["java.util.UnknownFormatConversionException" "%5"]
                        ["java.util.UnknownFormatConversionException" "%.d" 1]
                        ["java.util.UnknownFormatConversionException" "%5--d" 1] ["java.util.UnknownFormatConversionException" "%q" 1]
                        ["java.util.MissingFormatWidthException" "%-d" 1] ["java.util.MissingFormatWidthException" "%0d" 1]
                        ["java.util.DuplicateFormatFlagsException" "%--5d" 1] ["java.util.DuplicateFormatFlagsException" "%++d" 1]
                        ["java.util.MissingFormatArgumentException" "%s"] ["java.util.MissingFormatArgumentException" "%3$s" 1]
                        ["java.util.IllegalFormatConversionException" "%d" 1.5] ["java.util.IllegalFormatConversionException" "%d" "a"]]]
    (is (= cls (try (apply format call) (catch Throwable t (.getName (class t))))) (pr-str call)))
  (is (= "Flags = '+'" (try (format "%++d" 1) (catch Throwable t (ex-message t))))))

(defn bytes-model [units] (vec (mapcat (fn [u] (case u "a" [97] "é" [-61 -87] "€" [-30 -126 -84] "😀" [-16 -97 -104 -128])) units)))

(deftest text-and-bytes-across-every-cut
  (testing "each character length, begun at each distance from the ends of the first pieces"
    (doseq [ch ["é" "€" "😀"] base [4096 8192] back (range 0 5)]
      (let [units (concat (repeat (- base back) "a") [ch] (repeat 7 "a")) s (apply str units) b (.getBytes ^String s "UTF-8")]
        (is (= (bytes-model units) (vec b)))
        (is (= s (String. b "UTF-8"))))))
  (testing "mixed text longer than 65,535 bytes"
    (let [units (take 30000 (cycle ["a" "é" "€" "😀" "a" "a" "é"])) s (apply str units) b (.getBytes ^String s "UTF-8")]
      (is (= (count (bytes-model units)) (count b)))
      (is (= (bytes-model units) (vec b)))
      (is (= s (String. b "UTF-8")))))
  (testing "a cut character is one replacement; a stray byte its own"
    (doseq [n [0 1 4094 4095 4096 4097]]
      (let [pre (repeat n 97)]
        (is (= (str (apply str (repeat n "a")) "\uFFFD") (String. (byte-array (concat pre [-30 -126])) "UTF-8")))
        (is (= (str (apply str (repeat n "a")) "\uFFFDb") (String. (byte-array (concat pre [-128 98])) "UTF-8")))
        (is (= (str (apply str (repeat n "a")) "\uFFFDb") (String. (byte-array (concat pre [-16 -97 98])) "UTF-8")))))))
