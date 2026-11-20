(ns proto2 (:require [clojure.string :as str]))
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
;; P3: the stage chain written into the loop over the line (the shape site-inlining gives), key still a string
(defn fold-chunk-p3 [lr]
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
                  line (vs.core/bw-view leaf p ce)
                  i (str/index-of line ";")
                  name (subs line 0 i)
                  s0 (subs line (inc i))
                  neg (= (first s0) \-)
                  s (if neg (subs s0 1) s0)
                  dot (str/index-of s ".")
                  v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))
                  t (if neg (- v) v)
                  o (add-row__agg tab name t)]
              (if (= o 2) (throw (ex-info "deopt" {})) (recur (inc le))))
            (vs.ThreadUnsafePscr/to-persistent! tab))))
      (finally (vs.ThreadUnsafePscr/close! tab)))))
(def t3 (System/nanoTime))
(def r3 (fold-chunk-p3 whole))
(println "P3 chain inlined over a bw-view line, string key: ms" (ms t3) "equal" (= ref r3))
