;; byte_loop_keys_test.vs — THE BYTE LOOP's keys (macros.vs THE INLINE PROBE, -agg-byte-loop-defn, 2026-11-24).
;; A line fold over a text's chunks looks each row's key up in its chunk's table by the key's BYTES, in line: a hash of
;; the bytes, a walk of the table, a byte compare. This file is the rows that lookup can get wrong — keys that share a
;; prefix across the 8-byte steps of the hash and of the compare, keys equal but for one byte, multi-byte UTF-8 keys,
;; enough distinct keys that the table grows inside one chunk, CRLF lines, and the keys the in-line text refuses and
;; hands to the row that asks the kernel (empty, led by ':' or a control byte, 5,000 bytes long).
;; It is plain Clojure: every site is (reduce merge-stats {} (pmap fold-chunk (partition-all N LINES))) over
;; (def LINES (str/split-lines TEXT)), which the direct fold walk's arm A' takes. Every expected value is JVM Clojure
;; 1.12.0's (the file runs there unchanged: 0 failures, 2026-11-24), and each site is also compared with `plain`, the
;; same fold one row at a time with no chunk, no transient and no pmap.
(ns byte-loop-keys-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

;; the fold as one loop over the rows: what every site below must answer
(defn plain [ls]
  (reduce (fn [m l]
            (let [[k t] (parse-line l)
                  s (get m k)]
              (assoc m k (if s [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))] [t t t 1]))))
          {} ls))

;; one number of a whole answer: every key's length and every field
(defn checksum [m]
  (reduce + 0 (map (fn [[k s]] (+ (count k) (nth s 0) (nth s 1) (nth s 2) (nth s 3))) m)))

(defn rows [ks reps]
  (vec (for [r (range reps) k ks] (str k ";" (if (odd? r) "-" "") r "." (mod (+ r (count k)) 10)))))

;; ── A: keys that share a prefix, 1 to 24 bytes (7 8 9 and 15 16 17 cross a word), and keys equal but for one byte ──
(def keys-prefix (mapv (fn [n] (subs "abcdefghijklmnopqrstuvwxyz" 0 n)) (range 1 25)))
(def keys-onebyte (mapv (fn [i] (str (subs "qqqqqqqqqqqqqqqqq" 0 i) "X" (subs "qqqqqqqqqqqqqqqqq" (inc i)))) (range 17)))
(def lines-a (rows (concat keys-prefix keys-onebyte) 7))
(def text-a (str (str/join "\n" lines-a) "\n"))
(def ls-a (str/split-lines text-a))
(def got-a (reduce merge-stats {} (pmap fold-chunk (partition-all 50 ls-a))))

;; ── B: multi-byte UTF-8 keys, and a key that differs from another by a space at either end ──
(def keys-utf ["Zürich" "São Paulo" "Ürümqi" "東京" "Zürich " " Zürich" "Z" "Zü"])
(def lines-b (rows keys-utf 9))
(def text-b (str (str/join "\n" lines-b) "\n"))
(def ls-b (str/split-lines text-b))
(def got-b (reduce merge-stats {} (pmap fold-chunk (partition-all 16 ls-b))))

;; ── C: 3,000 distinct keys, three rows each, in chunks of 4,000: a chunk's table grows while it is read ──
(def keys-many (mapv (fn [i] (str "station-" i)) (range 3000)))
(def lines-c (rows keys-many 3))
(def text-c (str (str/join "\n" lines-c) "\n"))
(def ls-c (str/split-lines text-c))
(def got-c (reduce merge-stats {} (pmap fold-chunk (partition-all 4000 ls-c))))

;; ── D: CRLF lines, and no newline after the last ──
(def lines-d (rows ["Abha" "Bern" "Abhab" "Ab"] 11))
(def text-d (str/join "\r\n" lines-d))
(def ls-d (str/split-lines text-d))
(def got-d (reduce merge-stats {} (pmap fold-chunk (partition-all 7 ls-d))))

;; ── E: keys the in-line lookup hands on — empty, led by ':' or by a control byte, 5,000 bytes — among ones it takes ──
(def long-key (apply str (repeat 5000 "k")))
(def keys-odd ["" ":colon" (str (char 3) "ctl") (str (char 7) "bel") long-key "plain" "p"])
(def lines-e (rows keys-odd 5))
(def text-e (str (str/join "\n" lines-e) "\n"))
(def ls-e (str/split-lines text-e))
(def got-e (reduce merge-stats {} (pmap fold-chunk (partition-all 9 ls-e))))

(deftest prefix-and-one-byte-keys
  (is (= (plain lines-a) got-a))
  (is (= 41 (count got-a)))
  (is (= [-53 31 64 7] (get got-a "abcdefgh")))
  (is (= [-54 42 65 7] (get got-a "abcdefghi")))
  (is (= [-52 40 63 7] (get got-a "abcdefg")))
  (is (= [-52 40 63 7] (get got-a "qqqqqqqqXqqqqqqqq")))
  (is (= (get got-a "Xqqqqqqqqqqqqqqqq") (get got-a "qqqqqqqqqqqqqqqqX")))
  (is (nil? (get got-a "qqqqqqqqqqqqqqqqq")))
  (is (= 2799 (checksum got-a))))

(deftest utf8-keys
  (is (= (plain lines-b) got-b))
  (is (= 8 (count got-b)))
  (is (= [-73 40 84 9] (get got-b "Zürich")))
  (is (= [-74 51 85 9] (get got-b "Zürich ")))
  (is (= [-74 51 85 9] (get got-b " Zürich")))
  (is (= [-79 36 80 9] (get got-b "東京")))
  (is (= 532 (checksum got-b))))

(deftest a-table-that-grows-in-a-chunk
  (is (= (plain lines-c) got-c))
  (is (= 3000 (count got-c)))
  (is (= [-10 20 21 3] (get got-c "station-0")))
  (is (= [-13 13 24 3] (get got-c "station-2999")))
  (is (= 114880 (checksum got-c))))

(deftest crlf-lines
  (is (= (plain lines-d) got-d))
  (is (= ["Abha;0.4" "Bern;0.4" "Abhab;0.5" "Ab;0.2"] (take 4 ls-d)))
  (is (= 4 (count got-d)))
  (is (= [-93 49 104 11] (get got-d "Abha")))
  (is (= [-94 60 105 11] (get got-d "Abhab")))
  (is (= [-91 47 102 11] (get got-d "Ab")))
  (is (= 308 (checksum got-d))))

(deftest keys-handed-to-the-kernel-row
  (is (= (plain lines-e) got-e))
  (is (= 7 (count got-e)))
  (is (= [-33 22 44 5] (get got-e "")))
  (is (= [-39 18 40 5] (get got-e ":colon")))
  (is (= [-37 26 48 5] (get got-e (str (char 3) "ctl"))))
  (is (= [-33 22 44 5] (get got-e long-key)))
  (is (= [-38 27 49 5] (get got-e "plain")))
  (is (= 5286 (checksum got-e))))
