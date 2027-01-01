(ns utf8-decode-edges-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))
;; UTF-8 bytes to text and back where the decoder's shortcuts could be wrong: every malformed and cut-off shape, and
;; characters across 4,096, 8,192, 10,216 and 16,384 bytes. Plain Clojure: every expected value is the JDK's, from
;; sun.nio.cs.UTF_8's malformed lengths. `vs test` runs it on a pair from before the change and after it.

(defn- ba [xs] (byte-array (map unchecked-byte xs)))
(defn- cps [xs] (mapv int (String. (ba xs) "UTF-8")))
(defn- read-line-of [b]   ;; the first line a UTF-8 reader gives over the byte[] b ("" for none)
  (or (.readLine (java.io.BufferedReader. (java.io.InputStreamReader. (java.io.ByteArrayInputStream. b) "UTF-8"))) ""))
(def R 65533)

;; [bytes, the UTF-16 units they decode to]
(def rows
  [[[] []]
   [[0x7F] [0x7F]]
   [[0xC2 0x80] [0x80]]
   [[0xDF 0xBF] [0x7FF]]
   [[0xE0 0xA0 0x80] [0x800]]
   [[0xED 0x9F 0xBF] [0xD7FF]]
   [[0xEE 0x80 0x80] [0xE000]]
   [[0xEF 0xBF 0xBF] [0xFFFF]]
   [[0xF0 0x90 0x80 0x80] [0xD800 0xDC00]]
   [[0xF4 0x8F 0xBF 0xBF] [0xDBFF 0xDFFF]]
   ;; stray, overlong and out-of-range leads
   [[0x80] [R]]
   [[0xBF 97] [R 97]]
   [[0xC0 0x80] [R R]]
   [[0xC1 0xBF] [R R]]
   [[0xE0 0x80 0x80] [R R R]]
   [[0xE0 0x9F 0xBF] [R R R]]
   [[0xF0 0x80 0x80 0x80] [R R R R]]
   [[0xF0 0x8F 0xBF 0xBF] [R R R R]]
   [[0xF4 0x90 0x80 0x80] [R R R R]]
   [[0xF5 0x80 0x80 0x80] [R R R R]]
   [[0xFF] [R]]
   ;; an encoded surrogate is one unit of three bytes
   [[0xED 0xA0 0x80] [R]]
   [[0xED 0xBF 0xBF 97] [R 97]]
   [[0xED 0xA0 0xBD 0xED 0xB8 0x80] [R R]]
   ;; a wrong byte inside a character
   [[0xC2 65] [R 65]]
   [[0xE2 0x28 0xA1] [R 0x28 R]]
   [[0xE2 0x82 0x28] [R 0x28]]
   [[0xF0 0x9F 65 65] [R 65 65]]
   [[0xF0 0x9F 0x98 65] [R 65]]
   [[0xE2 0x82 0xE2 0x82 0xAC] [R 0x20AC]]
   ;; cut off by the end
   [[0xC2] [R]]
   [[0xE2] [R]]
   [[0xE2 0x82] [R]]
   [[0xF0] [R]]
   [[0xF0 0x9F] [R]]
   [[0xF0 0x9F 0x98] [R]]
   [[97 0xED 0xA0] [97 R]]])

(deftest every-shape
  (doseq [[in out] rows]
    (is (= out (cps in)) (str "String. of " in))
    (is (= out (mapv int (read-line-of (ba in)))) (str "a reader over " in))))

(deftest every-shape-after-and-before-text
  ;; behind 0-9 ASCII bytes the shape starts at every place of the 8-byte step; ASCII follows it
  (doseq [[in out] rows
          :let [whole (concat in [98 99])]
          :when (not (contains? #{[0xC2] [0xE2] [0xE2 0x82] [0xF0] [0xF0 0x9F] [0xF0 0x9F 0x98] [97 0xED 0xA0]} in))
          pad (range 10)]
    (is (= (vec (concat (repeat pad 97) out [98 99])) (cps (concat (repeat pad 97) whole))) (str pad " then " in))))

(def edges [4096 8192 10216 16384])
(def tail "é€😀z")   ;; 2, 3, 4 and 1 bytes

(deftest characters-across-the-edges
  (doseq [n edges d (range 11)]
    (let [s (str (apply str (repeat (- n d) \a)) tail (apply str (repeat 20 \b)))
          b (.getBytes s "UTF-8")]
      (testing (str n " less " d)
        (is (= (+ (- n d) 10 20) (alength b)))
        (is (= [-61 -87 -30 -126 -84 -16 -97 -104 -128 122] (mapv #(aget b (+ (- n d) %)) (range 10))))
        (is (= s (String. b "UTF-8")))
        (is (= s (read-line-of b)))))))

(deftest malformed-across-the-edges
  (doseq [n edges d (range 4) [bad units] [[[0xF0 0x9F 0x98] 1] [[0xE0 0x80 0x80] 3] [[0xED 0xA0 0x80] 1] [[0xC0] 1]]]
    (let [pad (repeat (- n d) 97)
          want (str (apply str (repeat (- n d) \a)) (apply str (repeat units (char R))) "bc")
          b (ba (concat pad bad [98 99]))]
      (is (= want (String. b "UTF-8")) (str n " less " d ", " bad))
      (is (= want (read-line-of b)) (str "read: " n " less " d ", " bad)))))

(deftest get-bytes
  (is (= [] (vec (.getBytes "" "UTF-8"))))
  (is (= [1 127 -62 -128] (vec (.getBytes (str (char 1) (char 127) (char 128)) "UTF-8"))))
  (let [b (.getBytes "abc" "UTF-8")]
    (is (bytes? b))
    (aset b 0 (byte -5))
    (is (= [-5 98 99] (vec b))))
  (doseq [n [4095 4096 4097 8192 8193]]
    (let [b (.getBytes (apply str (repeat n \q)) "UTF-8")]
      (is (= n (alength b)))
      (is (= #{113} (set b))))))
