;; a6: fold-chunk__aggl alone with its direct callees; nothing else in the unit.
(ns a6
  (:require [clojure.string :as str]))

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

(defn fold-chunk__aggl [lf c]
  (no-fuse (if (identical? (deref (var add-row)) add-row__aggcap)
    (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)]
      (if (nil? tab)
        (fold-chunk (vs.core/line-range lf (nth c 0) (nth c 1) (nth c 2)))
        (try
          (let [base (long (+ (vs.core/rt-addr lf) 24)) lhi (long (nth c 1)) llim (long (nth c 2))]
            (loop [p (long (nth c 0))]
              (if (< p llim)
                (let [le (loop [q p] (if (< q lhi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) lhi))
                      ce (if (< le lhi) (if (< p le) (if (= (mmap/u8 (+ base (dec le))) 13) (dec le) le) le) le)
                      x (vs.core/bw-view lf p ce)
                      y (parse-line x)
                      o (add-row__agg tab (nth y 0 nil) (nth y 1 nil))]
                  (if (= o 2)
                    (let [pp (vs.ThreadUnsafePscr/to-persistent! tab)]
                      (persistent! (reduce add-row (transient pp) (map parse-line (vs.core/line-range lf p lhi llim)))))
                    (recur (inc le))))
                (vs.ThreadUnsafePscr/to-persistent! tab))))
          (finally (vs.ThreadUnsafePscr/close! tab)))))
    (fold-chunk (vs.core/line-range lf (nth c 0) (nth c 1) (nth c 2))))))
