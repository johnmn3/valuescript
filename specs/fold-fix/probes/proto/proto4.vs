(ns proto4 (:require [clojure.string :as str]))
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
;; P5: P4's row with the table hit inline (probe + ld64/st64!), the miss through add-row-w!
(defn fold-chunk-p5 [lr]
  (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)]
    (try
      (let [lp (vs.core/prog-h-line-parts lr)
            leaf (nth lp 0)
            base (long (+ (vs.core/rt-addr leaf) 24))
            hi (long (nth lp 2))
            lim (long (nth lp 3))]
        (loop [p (long (nth lp 1))]
          (if (< p lim)
            (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
                  neg (= (mmap/u8 (+ base (inc sc))) 45)
                  d (if neg (+ sc 2) (inc sc))
                  tv (loop [q d acc 0]
                       (let [b (mmap/u8 (+ base q))]
                         (if (= b 46)
                           (+ (* acc 10) (- (mmap/u8 (+ base (inc q))) 48))
                           (recur (inc q) (+ (* acc 10) (- b 48))))))
                  t (if neg (- tv) tv)
                  le (loop [q (inc sc)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))
                  slot (vs.ThreadUnsafePscr/probe tab (+ base p) (- sc p))]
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
            (vs.ThreadUnsafePscr/to-persistent! tab))))
      (finally (vs.ThreadUnsafePscr/close! tab)))))
(def t5 (System/nanoTime))
(def r5 (fold-chunk-p5 whole))
(println "P5 byte row + inline table hit: ms" (ms t5) "equal" (= ref r5))
