(ns proto5 (:require [clojure.string :as str]))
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
;; P6: P5 with the hit's fields read and written in place (the slot's words at slot + 24 + 8i), probe the one call
(defn fold-chunk-p6 [lr]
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
                  slot (long (vs.ThreadUnsafePscr/probe tab (+ base p) (- sc p)))]
              (if (= slot 2)
                (throw (ex-info "deopt" {}))
                (if (< slot 0)
                  (let [o (vs.ThreadUnsafePscr/add-row-w! tab leaf p sc t t t 1 0 0 0)]
                    (if (= o 2) (throw (ex-info "deopt" {})) (recur (inc le))))
                  (let [f (+ slot 24)
                        w0 (mmap/i64 f)
                        w1 (mmap/i64 (+ f 8))
                        w2 (mmap/i64 (+ f 16))
                        w3 (mmap/i64 (+ f 24))]
                    (do (mmap/i64! f (if (< t w0) t w0))
                        (mmap/i64! (+ f 8) (+ w1 t))
                        (mmap/i64! (+ f 16) (if (> t w2) t w2))
                        (mmap/i64! (+ f 24) (+ w3 1))
                        (recur (inc le)))))))
            (vs.ThreadUnsafePscr/to-persistent! tab))))
      (finally (vs.ThreadUnsafePscr/close! tab)))))
(def t6 (System/nanoTime))
(def r6 (fold-chunk-p6 whole))
(println "P6 byte row + probe + fields in place: ms" (ms t6) "equal" (= ref r6))
;; P7: the byte row with no table at all (scan + parse, the values summed)
(defn parse-only [lr]
  (let [lp (vs.core/prog-h-line-parts lr)
        leaf (nth lp 0)
        base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (nth lp 2))
        lim (long (nth lp 3))]
    (loop [p (long (nth lp 1)) acc 0]
      (if (< p lim)
        (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
              neg (= (mmap/u8 (+ base (inc sc))) 45)
              d (if neg (+ sc 2) (inc sc))
              tv (loop [q d a 0]
                   (let [b (mmap/u8 (+ base q))]
                     (if (= b 46)
                       (+ (* a 10) (- (mmap/u8 (+ base (inc q))) 48))
                       (recur (inc q) (+ (* a 10) (- b 48))))))
              t (if neg (- tv) tv)
              le (loop [q (inc sc)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))]
          (recur (inc le) (+ acc t)))
        acc))))
(def t7 (System/nanoTime))
(def r7 (parse-only whole))
(println "P7 byte row, no table: ms" (ms t7) "sum" r7)
