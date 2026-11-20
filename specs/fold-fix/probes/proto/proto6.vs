(ns proto6 (:require [clojure.string :as str]))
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
;; P8: the key a window with the table hit inline (P5's table path); the value by the program's own parse-tenths over
;; the value field as a string — what a rule reading only the tuple's key spelling could emit
(defn fold-chunk-p8 [lr]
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
                  sc (loop [q p] (if (< q ce) (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))) ce))
                  t (parse-tenths (vs.core/bw-view leaf (inc sc) ce))]
              (if (vs.core/rt-int32? t)
                (let [slot (vs.ThreadUnsafePscr/probe tab (+ base p) (- sc p))]
                  (if (= slot 2)
                    (throw (ex-info "deopt" {}))
                    (if (< slot 0)
                      (let [o (vs.ThreadUnsafePscr/add-row-w! tab leaf p sc t t t 1 0 0 0)]
                        (if (= o 2) (throw (ex-info "deopt" {})) (recur (inc le))))
                      (let [w0 (min (vs.ThreadUnsafePscr/ld64 tab slot 0) t)
                            w1 (+ (vs.ThreadUnsafePscr/ld64 tab slot 1) t)
                            w2 (max (vs.ThreadUnsafePscr/ld64 tab slot 2) t)
                            w3 (+ (vs.ThreadUnsafePscr/ld64 tab slot 3) 1)]
                        (do (vs.ThreadUnsafePscr/st64! tab slot 0 w0)
                            (vs.ThreadUnsafePscr/st64! tab slot 1 w1)
                            (vs.ThreadUnsafePscr/st64! tab slot 2 w2)
                            (vs.ThreadUnsafePscr/st64! tab slot 3 w3)
                            (recur (inc le)))))))
                (throw (ex-info "deopt" {}))))
            (vs.ThreadUnsafePscr/to-persistent! tab))))
      (finally (vs.ThreadUnsafePscr/close! tab)))))
(def t8 (System/nanoTime))
(def r8 (fold-chunk-p8 whole))
(println "P8 window key + inline table hit, value by parse-tenths over a string: ms" (ms t8) "equal" (= ref r8))
;; P8b: the value field's string made and dropped, nothing parsed (the price of that one string)
(defn one-string [lr]
  (let [lp (vs.core/prog-h-line-parts lr)
        leaf (nth lp 0)
        base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (nth lp 2))
        lim (long (nth lp 3))]
    (loop [p (long (nth lp 1)) n 0]
      (if (< p lim)
        (let [le (loop [q p] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))
              sc (loop [q p] (if (< q le) (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))) le))
              s (vs.core/bw-view leaf (inc sc) le)]
          (recur (inc le) (+ n (count s))))
        n))))
(def t9 (System/nanoTime))
(def r9 (one-string whole))
(println "P8b one bw-view string a row, counted: ms" (ms t9) "chars" r9)
(def t10 (System/nanoTime))
(def r10 (loop [i 0 acc 0] (if (< i 500000) (recur (inc i) (+ acc (parse-tenths "-12.3"))) acc)))
(println "P8c parse-tenths of a constant string x 500000: ms" (ms t10) "sum" r10)
