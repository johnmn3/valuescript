(ns proto1 (:require [clojure.string :as str]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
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
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(def text (wasi/path-read file))
(def nb (vs.core/rt-text-bytes text))
(def lim (vs.core/line-range-lim text nb))
(def whole (vs.core/line-range text 0 nb lim))
(def t0 (System/nanoTime))
(def ref (fold-chunk whole))
(println "REF fold-chunk (compiler's line arm) over the whole text: ms" (ms t0) "stations" (count ref))
;; P1: n lines skipped by a byte loop
(defn skip-lines [leaf p0 hi0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24)) hi (long hi0) n (long n0)]
    (loop [q (long p0) k 0]
      (if (< k n)
        (if (< q hi)
          (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
          (+ hi 1))
        q))))
(def t1 (System/nanoTime))
(def e1 (skip-lines text 0 nb 500000))
(println "P1 skip 500000 lines by a byte loop: ms" (ms t1) "end" e1 "bytes" nb)
;; P2: the line arm with an inline byte scan, the line a bw-view string, the row as the compiler writes it
(defn fold-chunk-p2 [lr]
  (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)]
    (try
      (let [lp (vs.core/prog-h-line-parts lr)
            leaf (nth lp 0)
            base (long (+ (vs.core/rt-addr leaf) 24))
            hi (long (nth lp 2))
            lim (long (nth lp 3))]
        (loop [p (long (nth lp 1))]
          (if (< p lim)
            (let [le (loop [q p] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))
                  ce (if (< le hi) (if (< p le) (if (= (mmap/u8 (+ base (dec le))) 13) (dec le) le) le) le)
                  x (vs.core/bw-view leaf p ce)
                  y (parse-line x)
                  o (add-row__agg tab (nth y 0 nil) (nth y 1 nil))]
              (if (= o 2) (throw (ex-info "deopt" {})) (recur (inc le))))
            (vs.ThreadUnsafePscr/to-persistent! tab))))
      (finally (vs.ThreadUnsafePscr/close! tab)))))
(def t2 (System/nanoTime))
(def r2 (fold-chunk-p2 whole))
(println "P2 inline scan + bw-view line + parse-line + helper: ms" (ms t2) "equal" (= ref r2))
;; P2b: the scan alone (no line made, no row)
(defn scan-only [lr]
  (let [lp (vs.core/prog-h-line-parts lr)
        leaf (nth lp 0)
        base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (nth lp 2))
        lim (long (nth lp 3))]
    (loop [p (long (nth lp 1)) n 0]
      (if (< p lim)
        (let [le (loop [q p] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))]
          (recur (inc le) (inc n)))
        n))))
(def t3 (System/nanoTime))
(def n3 (scan-only whole))
(println "P2b the line scan alone: ms" (ms t3) "lines" n3)
