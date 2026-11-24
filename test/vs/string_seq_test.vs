(ns string-seq-test
  (:require [clojure.test :refer [deftest is testing]]))
;; UP1 A2: a user namespace's `byte` is Clojure's checked cast; the one-byte string of vs/docs/abi.md §Bytes is
;; `vs.core/byte` (MEASURED on chain s6: (byte 233) threw "Value out of range for byte: 233")

;; How a string seqs: as its CHARACTERS (UP1 A1: a char is a value class of its own, never a one-character string),
;; read off the bytes by UTF-8 — a byte that begins no well-formed sequence is a character of its own (its code point
;; the byte, its text the byte), so the characters partition the bytes and `(apply str (seq s))` is s for every byte
;; string. On the base `first` read one byte as a Latin-1 character and every other seq reader trapped raw.

(defn- bs [& codes] (apply bytes (map vs.core/byte codes)))
(defn- nbytes [c] (.-length (str c)))                     ;; a char's UTF-8 byte count

(deftest seq-first-rest-next
  (is (= [\a \b \c] (vec (seq "abc"))))
  (is (= \a (first "abc")))
  (is (= [\b \c] (vec (rest "abc"))))
  (is (= [\b \c] (vec (next "abc"))))
  (is (nil? (next "a")))
  (is (nil? (seq "")))
  (is (nil? (first "")))
  (is (= [] (vec (rest ""))))
  (is (= \c (last "abc")))
  (is (= [\a \b] (vec (take 2 "abc"))))
  (is (= [\c] (vec (drop 2 "abc")))))

(deftest characters-are-utf8
  (is (= 1 (count (seq "é"))))
  (is (= \é (first "é")))
  (is (char? (first "é")))
  (is (= 233 (int (first "é"))))
  (is (= 2 (nbytes (first "é"))))
  (is (= [\日 \本] (vec (seq "日本"))))
  (is (= 3 (nbytes (first "日本"))))
  ;; B1: a char is a UTF-16 unit, as Clojure's — U+1F600 is two, its surrogates, each held in its 3-byte form
  (is (= 2 (count (seq "😀"))))
  (is (= 3 (nbytes (first "😀"))))
  (is (= 55357 (int (first "😀"))))
  (is (= [\x \é \y] (vec (seq "xéy")))))

(deftest malformed-bytes-are-characters-of-their-own
  (is (= [(bs 192) "A"] (mapv str (seq (bs 192 65)))))
  (is (= 192 (int (first (bs 192 65)))))
  (is (= [(bs 193) (bs 128)] (mapv str (seq (bs 193 128)))))
  (is (= 2 (count (seq (bs 230 151)))))                    ;; a cut-off 3-byte sequence: its lead, then a lone continuation
  (is (= 3 (count (seq (bs 224 128 128)))))               ;; overlong
  (is (= 1 (count (seq (bs 237 160 128)))))               ;; a lone surrogate: one char, as Clojure holds one (B1)
  (is (= 4 (count (seq (bs 244 144 128 128)))))          ;; past U+10FFFF
  (is (= 2 (count (seq (bs 245 255)))))
  (is (= 2 (count (seq (bs 240 159 152 128)))))          ;; well-formed U+1F600: two chars, its surrogates (B1)
  (is (= (bs 128) (str (first (bs 128 65))))))

(deftest the-characters-partition-the-bytes
  (let [all (apply bytes (map vs.core/byte (range 256)))
        cs (seq all)]
    (is (= all (apply str cs)))
    (is (= 256 (reduce + (map nbytes cs)))))
  (let [s (bs 192 65 230 151 165 255 0 127)]
    (is (= s (apply str (seq s))))
    (is (= ["A" (bs 230 151 165)] (mapv str (take 2 (rest (seq s))))))))

(deftest seq-readers-over-a-string
  (is (true? (every? (fn [c] true) "12")))
  (is (true? (every? (fn [c] (some #{c} [\0 \1 \2 \3])) "1203")))
  (is (= \b (some #{\b} "abc")))
  (is (nil? (some #{"b"} "abc")))
  (is (= [\a \b] (vec (map identity "ab"))))
  (is (= [\a \a] (vec (filter #{\a} "aba"))))
  (is (= "abc" (reduce str "" "abc")))
  (is (= [\a \b] (into [] "ab")))
  (is (= [\a \b] (vec "ab")))
  (is (= "abc" (apply str (seq "abc"))))
  (is (= #{\a \b} (set "aba")))
  (is (= 3 (count (vec "日本x")))))
