;; java.util.zip.CRC32 (src/java/util/zip/CRC32.vs) against the JDK's own values: the check value of "123456789"
;; (0xCBF43926, every CRC-32 catalogue's), the empty input, a range of a larger array, update(int) byte by byte, and
;; reset. The goldens are zlib's crc32 (the JDK's CRC32 is zlib's: python3 -c 'import zlib; print(zlib.crc32(b"..."))').
(ns java-util-zip-crc32-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- bytes-of [s] (byte-array (map (fn [ch] (int ch)) s)))

(defn- crc [b] (let [c (java.util.zip.CRC32.)] (.update c b) (.getValue c)))

(deftest the-jdk-values
  (testing "the catalogue's check value, and the empty input"
    (is (= 3421780262 (crc (bytes-of "123456789"))))
    (is (= 0 (crc (byte-array 0)))))
  (testing "values past 2^31, and bytes past 127 (a byte array's signed bytes)"
    (is (= 2601322737 (crc (byte-array [65 65 65 65]))) "AAAA")
    (is (= 4294967295 (crc (byte-array [-1 -1 -1 -1]))) "FF FF FF FF")
    (is (= 1854454511 (crc (byte-array [-128 127 -2 1]))) "80 7F FE 01")
    (is (= 891568578 (crc (bytes-of "abc")))))
  (testing "update(b, off, len) over a range, and update(int) byte by byte, answer the whole array's value"
    (let [b (bytes-of "xx123456789yy") c (java.util.zip.CRC32.)]
      (.update c b 2 9)
      (is (= 3421780262 (.getValue c))))
    (let [c (java.util.zip.CRC32.)]
      (doseq [ch "123456789"] (.update c (int ch)))
      (is (= 3421780262 (.getValue c)))))
  (testing "reset starts the value over"
    (let [c (java.util.zip.CRC32.)]
      (.update c (bytes-of "abc"))
      (.reset c)
      (is (= 0 (.getValue c)))
      (.update c (bytes-of "123456789"))
      (is (= 3421780262 (.getValue c))))))
