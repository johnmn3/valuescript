;; two readings of the character of s that starts at byte i, compared over 16,864 code points in four positions each
;; (alone, before a letter, twice between a letter and é, after U+0001): codepoints 16864, mismatches 0 on pair 7741c96927ecb319
(ns emo (:require [clojure.string :as str]))
(defn reader-a [s i n]
  (let [b (vs.core/rt-str-byte-at s i)]
    (if (< b 128)
      (vs.core/rt-char-of-code b)
      (let [t (vs.core/rt-ssub s i (if (< (+ i 4) n) (+ i 4) n))
            c (vs.core/rt-first-char t)]
        (if (if (>= b 240) (= (vs.core/rt-strlen c) 3) false) t c)))))
(defn reader-b [s i n]
  (let [t (vs.core/rt-ssub s i (if (< (+ i 4) n) (+ i 4) n))
        c (vs.core/rt-first-char t)]
    (if (if (= (vs.core/rt-strlen c) 3) (>= (vs.core/rt-str-byte-at t 0) 240) false) t c)))
(defn same? [a b] (and (= a b) (= (vs.core/rt-strlen a) (vs.core/rt-strlen b)) (= (char? a) (char? b)) (= (string? a) (string? b)) (= (vs.core/rt-char-code a) (vs.core/rt-char-code b))))
(defn cp [c] (if (< c 0x10000) (str (char c)) (str (char (+ 0xD800 (quot (- c 0x10000) 1024))) (char (+ 0xDC00 (rem (- c 0x10000) 1024))))))
(defn chk [s] (let [n (vs.core/rt-strlen s)]
  (loop [i 0 bad 0] (if (< i n)
    (let [a (reader-a s i n) b (reader-b s i n)] (recur (+ i (vs.core/rt-strlen b)) (if (same? a b) bad (inc bad)))) bad))))
(let [cps (concat (range 0 0x3000) (range 0x3000 0x10000 37) (range 0xD7F0 0xE010) (range 0x10000 0x110000 997) [0xFFFF 0x10000 0x1F600 0x10FFFF])
      r (reduce (fn [[n bad ex] c] (let [s (cp c) k (+ (chk s) (chk (str s "a")) (chk (str "a" s s "é")) (chk (str (char 1) s)))]
                  [(inc n) (+ bad k) (if (and (pos? k) (< (count ex) 8)) (conj ex c) ex)])) [0 0 []] cps)]
  (println "codepoints, mismatches, examples" (pr-str r)))
