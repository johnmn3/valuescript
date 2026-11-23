;; byte_row_test.vs — THE BYTE ROW (C11 lane A2, 2026-11-23; macros.vs -agg-byte-row): a spliced line fold whose stage
;; reads its line only through str/index-of, subs, parse-long, first, = and Long arithmetic — the stage's closure defns
;; inlined — is compiled to byte reads of the line's own bytes, its key probed in the table by its bytes
;; (vs.ThreadUnsafePscr/probe). Nothing is spelled by the program. The witness is the allocation a row: no line, key or
;; field string is made (vs.memstat). A stage that reads its line any other way keeps today's row, and every row the
;; byte row does not model — a
;; non-ASCII char before a literal subs offset, a parse-long it does not take, a key the table refuses — deopts to the
;; generic step from that row, so the answers are the generic fold's.
(ns byte-row-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.memstat :as ms]))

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

;; a stage that reads its line through an op the byte row does not serve (upper-case): today's row
(defn parse-upper [line]
  (let [i (str/index-of line ";")]
    [(str/upper-case (subs line 0 i)) (parse-tenths (subs line (inc i)))]))

(defn fold-upper [lines]
  (persistent! (reduce add-row (transient {}) (map parse-upper lines))))

(defn generic [pf lines]
  (persistent! (reduce (fn [a l] (add-row a (pf l))) (transient {}) lines)))

(def lines (vec (for [i (range 4000)] (str (nth ["Abha" "Bern" "Zürich" "São Paulo"] (mod i 4)) ";" (if (odd? i) "-" "") (mod i 97) "." (mod i 10)))))

;; rows the byte row hands back: a key the table refuses (":" first), a "+" sign, a 19-digit integer part (leading zeros)
(def odd-lines ["Abha;1.5" ":colon;2.0" "Abha;+3.5" "Bern;-0.0" "Bern;0000000000000000001.5" "Abha;-7.2"])

(defn text-of [ls] (str (str/join "\n" ls) "\n"))

;; bytes a row the byte row stays under (today's spliced row: 190 B a row on pair 38eb2ee8, lr1.vs)
(def byterow-bound 100)

(defn bytes-of [f x]
  (ms/lap!)
  (f x)
  (nth (ms/lap-bytes (ms/lap!)) 0))

(deftest the-line-fold-takes-the-byte-row
  (is (= (generic parse-line lines) (fold-chunk lines)) "the byte row answers the generic fold's map")
  (is (< (bytes-of fold-chunk lines) (* 4000 byterow-bound)) "no string a row: the byte row ran"))

(deftest the-line-range-chunk-takes-the-byte-row
  (let [lr (first (vs.core/prog-h-fold-line-chunks (text-of lines) 100000))]
    (is (vs.core/line-range? lr))
    (is (= (generic parse-line lines) (fold-chunk lr)) "a LineRange chunk: the generic fold's map, no line made")
    (is (< (bytes-of fold-chunk lr) (* 4000 byterow-bound)) "no string a row: the byte row ran")))

(deftest rows-it-does-not-model-deopt
  (is (= (generic parse-line odd-lines) (fold-chunk odd-lines)))
  (is (= (generic parse-line odd-lines)
         (fold-chunk (first (vs.core/prog-h-fold-line-chunks (text-of odd-lines) 100))))))

(deftest an-unserved-stage-falls-back
  (is (= (generic parse-upper lines) (fold-upper lines)))
  (is (> (bytes-of fold-upper lines) (* 4000 byterow-bound)) "upper-case is not served: today's row, its strings made"))
