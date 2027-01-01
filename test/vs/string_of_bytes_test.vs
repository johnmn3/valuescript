(ns string-of-bytes-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))
;; (String. byte[] …) reads the array without a vector (src/java/nio/charset/Charset.vs -array-bytes). Every expected value is Java 21's.
;; MEASURED before (2026-12-28, pair 7b174cfe60108016): the array was first made a persistent vector, then a string a
;; byte: 20 MB of text ran the slab out (rc 134, docs/receipts/2026-12-27-c12-census/string_ctor_trap.vs at 500,000)

(defn- fails [f] (try (f) :no-throw (catch Throwable e [(.getName (class e)) (ex-message e)])))
(defn- letters [n] (let [b (byte-array n)] (dotimes [i n] (aset b i (unchecked-byte (+ 97 (rem i 26))))) b))

(deftest whole-arrays
  (is (= "" (String. (byte-array 0))))
  (is (= ["abc" "abc" "abc"] [(String. (byte-array [97 98 99])) (String. (byte-array [97 98 99]) "UTF-8")
                              (String. (byte-array [97 98 99]) "US-ASCII")]))
  (testing "the array is copied"
    (let [b (byte-array [97 98 99]) s (String. b)] (aset b 0 (byte 122)) (is (= "abc" s))))
  (testing "a text led by U+0001 stays text"
    (let [s (String. (byte-array [1 97]))] (is (string? s)) (is (= [1 97] (mapv int s))))))

(deftest charsets
  (let [b (.getBytes "hé😀x" "UTF-8")]
    (is (= "hé😀x" (String. b) (String. b "UTF-8") (String. b 0 (alength b) "utf8"))))
  (is (= "é" (String. (byte-array [-23]) "ISO-8859-1")))
  (is (= "é€" (String. (byte-array [-23 -128]) "windows-1252")))
  (is (= [97 65533] (mapv int (String. (byte-array [97 -56]) "US-ASCII"))))
  (is (= "é😀" (String. (.getBytes "é😀" "UTF-16LE") "UTF-16LE")))
  (is (= [97 65533 65533 98] (mapv int (String. (byte-array [97 -64 -81 98])))))
  (is (= ["java.io.UnsupportedEncodingException" "nope"] (fails #(String. (byte-array [97]) "nope")))))

(deftest ranges
  (let [b (byte-array [97 98 99]) h (.getBytes "hé😀x" "UTF-8")]
    (is (= ["bc" "" "ab" "b"] [(String. b 1 2) (String. b 3 0) (String. b 0 2 "UTF-8") (String. b 1 1 "US-ASCII")]))
    (testing "a range that cuts a character"
      (is (= [233 65533] (mapv int (String. h 1 3 "UTF-8"))))
      (is (= [65533 65533] (mapv int (String. h 2 4)))))
    (testing "a range outside the array"
      (is (= ["java.lang.StringIndexOutOfBoundsException" "Range [0, 0 + 5) out of bounds for length 3"] (fails #(String. b 0 5))))
      (is (= ["java.lang.StringIndexOutOfBoundsException" "Range [-1, -1 + 2) out of bounds for length 3"] (fails #(String. b -1 2))))
      (is (= ["java.lang.StringIndexOutOfBoundsException" "Range [4, 4 + 0) out of bounds for length 3"] (fails #(String. b 4 0 "UTF-8"))))
      (is (= ["java.lang.StringIndexOutOfBoundsException" "Range [0, 0 + -1) out of bounds for length 3"] (fails #(String. b 0 -1)))))
    (is (= "java.io.UnsupportedEncodingException" (first (fails #(String. b 0 2 "nope")))))))

(deftest block-edges
  ;; the reader writes 4,096 bytes a block and joins the blocks
  (let [b (letters 70000) all (apply str (map char b))]
    (doseq [[o n] [[0 4095] [0 4096] [0 4097] [1 8192] [4095 4098] [65530 20] [3 69997]]]
      (is (= (subs all o (+ o n)) (String. b o n "UTF-8")) (str o " " n)))
    (testing "a character across a block's edge"
      (aset b 4095 (unchecked-byte 0xC3)) (aset b 4096 (unchecked-byte 0xA9))
      (is (= (str (subs all 0 4095) "é" (subs all 4097)) (String. b "UTF-8"))))))

(deftest a-read-makes-no-block-a-byte
  (let [b (letters 200000)
        blocks (fn [f] (f) (vs.core/start-alloc-tracking) (f) (reduce + (map :allocs (vs.core/stop-alloc-tracking))))]
    (is (< (blocks #(String. b 0 200000 "UTF-8")) 2000))
    (is (< (blocks #(String. b "UTF-8")) 2000))))

(deftest from-many-threads
  (let [b (letters 9000) s (String. b)]
    (is (every? #(= s %) (doall (pmap (fn [_] (String. b 0 9000 "UTF-8")) (range 64)))))))
