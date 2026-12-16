(ns fin-u7-arrays-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 7 — Java arrays as a type of their own (2026-10-07; program-runtime
;; $arr_kind, core.vs "UP1 FINISH, unit 7", macros.vs areduce-core / amap-core). Every expectation is JVM Clojure
;; 1.12.0's, read on the work's box. Before (MEASURED on the UP1 final collation's builder, 570ba338): byte-array,
;; char-array, object-array, bytes?, amap, areduce unresolved; into-array, to-array, aclone unserved; an int-array a
;; vector? and `=` to another of its items.

(deftest fu7-constructors-coerce
  (is (= [1 2 44] (vec (byte-array [1 2 300]))))
  (is (= [0 0] (vec (byte-array 2))))
  (is (= [1 2 0] (vec (byte-array 3 [1 2]))))
  (is (= [7 7 7] (vec (int-array 3 7))))
  (is (= [1 2] (vec (int-array [1.7 2]))))
  (is (= [1.0 2.0] (vec (double-array [1 2]))))
  (is (= [4464] (vec (short-array [70000]))))
  (is (= [1] (vec (long-array [1.9]))))
  (is (= [\a \b] (vec (char-array [\a \b]))))
  (is (= [\a \b] (vec (char-array "ab"))))
  (is (= [false false] (vec (boolean-array 2))))
  (is (= [nil nil] (vec (object-array 2))))
  (is (thrown? ClassCastException (byte-array [1 "a"]))))

(deftest fu7-arrays-are-their-own-type
  (is (= "[I" (.getName (class (int-array 1)))))
  (is (= "[B" (.getName (class (byte-array 1)))))
  (is (= "[Ljava.lang.Object;" (.getName (class (object-array 1)))))
  (is (= "[Ljava.lang.Object;" (.getName (class (to-array [1])))))
  (is (= "[Ljava.lang.Long;" (.getName (class (into-array [1 2])))))
  (is (= "[Ljava.lang.String;" (.getName (class (into-array String ["a"])))))
  (is (= "[I" (.getName (class (aclone (int-array [1 2]))))))
  (is (not (vector? (int-array 1))))
  (is (not (coll? (int-array 1))))
  (is (not (counted? (int-array 1))))
  (is (not (sequential? (int-array 1))))
  (is (not (indexed? (int-array 1))))
  (is (not (reversible? (int-array 1))))
  (is (not (associative? (int-array 1))))
  (is (seqable? (int-array 1)))
  (is (not= (int-array 1) (int-array 1)))
  (let [a (int-array 1)] (is (= a a)))
  (is (bytes? (byte-array 1)))
  (is (not (bytes? [1])))
  (is (bytes? (.getBytes "a"))))

(deftest fu7-reads-and-writes
  (let [a (int-array [1 2])]
    (is (= 3 (reduce + a)))
    (is (= 2 (nth a 1)))
    (is (= 2 (get a 1)))
    (is (= [1 2] (into [] a)))
    (is (= 2 (alength a)))
    (is (nil? (seq (int-array 0)))))
  (let [a (int-array 2)] (aset-int a 0 5.5) (is (= [5 0] (vec a))))
  (is (= 1.5 (aset-long (long-array 1) 0 1.5)))
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D4, D5; John's ruling, 2026-12-11): aset-int and
  ;; aset-byte store (int v) and (byte v), as clojure.core defines them, and those casts wrap a long to the width
  ;; (i32.wrap_i64, i64.extend8_s). Before: ArithmeticException "integer overflow" and IllegalArgumentException "Value
  ;; out of range for byte: 300", as the JVM's
  (let [a (int-array 1)] (aset-int a 0 3000000000) (is (= [-1294967296] (vec a))))
  (let [a (byte-array 2)] (aset-byte a 0 300) (is (= [44 0] (vec a))))
  (is (thrown? ArrayIndexOutOfBoundsException (aset (byte-array 2) 5 (byte 1))))
  (is (= "Index -1 out of bounds for length 2" (try (aget (object-array 2) -1) (catch ArrayIndexOutOfBoundsException e (ex-message e))))))

(deftest fu7-amap-areduce
  (let [a (long-array [1 2 3])]
    (is (= 6 (areduce a i s 0 (+ s (aget a i)))))
    (is (= [2 4 6] (vec (amap a i r (* 2 (aget a i))))))
    (is (= [1 2 3] (vec a))))
  (is (= 0 (areduce (long-array 0) i s 0 (+ s 1)))))

(deftest fu7-vector-of
  (is (= [1 2] (vec (vector-of :int 1 2))))
  (is (= [1.0 2.0] (vec (vector-of :double 1 2))))
  (is (= [1] (vec (vector-of :int 1.5))))
  (is (= [true false] (vec (vector-of :boolean true false))))
  (is (vector? (vector-of :int 1))))

(deftest fu7-charsets-over-byte-arrays
  (is (= "é" (String. (byte-array [233]) "windows-1252")))
  (is (= [97 65533 65533 98] (mapv int (String. (byte-array [97 -64 -81 98]) "UTF-8"))))
  (is (= [97 65533 98] (mapv int (String. (byte-array [97 -19 -96 -128 98]) "UTF-8"))))
  (is (= [65279 97] (mapv int (String. (byte-array [-17 -69 -65 97]) "UTF-8")))))

;; the String shims take a byte[] / char[] (java/lang/String.vs new-string, char-array?; toCharArray and Character/toChars
;; answer a char[]). Before (MEASURED on the b10 builder): (String. (.getBytes "abc")) threw ClassCastException "class [B
;; cannot be cast to class java.lang.String", (String/valueOf (char-array [\a \b])) answered "(\\a \\b)".
(deftest fu7-strings-of-arrays
  (is (= "abc" (String. (.getBytes "abc"))))
  (is (= [97 65533 65533 98] (mapv int (String. (byte-array [97 -64 -81 98])))))
  (is (= "héllo" (String. (.getBytes "héllo" "UTF-8") "UTF-8")))
  (is (= "abc" (String. (char-array [\a \b \c \d]) 0 3)))
  (is (= "ab" (String/valueOf (char-array [\a \b]))))
  (is (= "[C" (.getName (class (.toCharArray "ab")))))
  (is (= [\a \b] (vec (.toCharArray "ab"))))
  (is (= "[C" (.getName (class (Character/toChars 128512)))))
  (is (= "😀" (String. (Character/toChars 128512)))))

;; (apply vector-of t xs) at any count (c6329)
(deftest fu7-apply-vector-of
  (let [v (apply vector-of :int (range 40)) w (apply vector-of :long (range 1100))]
    (is (= [40 35 780 true] [(count v) (nth v 35) (reduce + v) (= v (vec (range 40)))]))
    (is (= [1100 1050 true 1100] [(count w) (nth w 1050) (= (vec w) (vec (range 1100))) (count (seq w))]))
    (is (= [1 2] (apply vector-of :int [1 2])))))
