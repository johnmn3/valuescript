;; byte_row_test.vs — THE BYTE ROW (C11 lane A2, 2026-11-23; macros.vs -agg-byte-row): a spliced line fold whose stage
;; reads its line only through str/index-of, subs, parse-long, first, = and Long arithmetic — the stage's closure defns
;; inlined — is compiled to byte reads of the line's own bytes, its key probed in the table by its bytes
;; (in line for a row whose key is already in the table — macros.vs THE INLINE PROBE, 2026-11-24 — else
;; vs.ThreadUnsafePscr/probe). Nothing is spelled by the program. The byte row is the row wherever its tests hold (no
;; switch since 2026-11-24; it runs in a frame of its own, THE BYTE LOOP): the answers must be the generic fold's.
;; A stage that reads its line any other way keeps the per-row arm, and every row the byte row does not model — a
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

;; bytes a fold allocates, printed as the run's receipt (VS_BYTEROW=1 against unset)
(defn bytes-of [f x]
  (ms/lap!)
  (f x)
  (let [b (nth (ms/lap-bytes (ms/lap!)) 0)] (println "BYTE-ROW bytes" b) b))

(deftest the-line-fold-takes-the-byte-row
  (is (= (generic parse-line lines) (fold-chunk lines)) "the byte row answers the generic fold's map")
  (is (pos? (bytes-of fold-chunk lines))))

;; (a chunk was a LineRange struct until 2026-11-24; it is a line chunk now — core.vs prog-h-line-chunk — because a
;; LineRange's build hashes the whole text. The line arm's door takes both: vs.core/prog-h-line-parts.)
(deftest the-line-chunk-takes-the-byte-row
  (let [lr (first (vs.core/prog-h-fold-line-chunks (text-of lines) 100000))]
    (is (some? (vs.core/prog-h-line-parts lr)) "the chunk is one the line arm's door takes")
    (is (= (generic parse-line lines) (fold-chunk lr)) "a line chunk: the generic fold's map, no line made")
    (is (pos? (bytes-of fold-chunk lr)))))

(deftest rows-it-does-not-model-deopt
  (is (= (generic parse-line odd-lines) (fold-chunk odd-lines)))
  (is (= (generic parse-line odd-lines)
         (fold-chunk (first (vs.core/prog-h-fold-line-chunks (text-of odd-lines) 100))))))

(deftest an-unserved-stage-falls-back
  (is (= (generic parse-upper lines) (fold-upper lines)) "upper-case is not served: today's row"))
