(ns fold-site-test (:require [clojure.string :as str]))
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
(defn s1-serial [lines]
  (reduce merge-stats {}
          (map (fn [chunk] (persistent! (reduce add-row (transient {}) (map parse-line chunk))))
               (partition-all 64 lines))))
(defn s1-site [lines]
  (reduce merge-stats {} (pmap fold-chunk (partition-all 64 lines))))
(def text (slurp "data500.txt"))
(def lines (str/split-lines text))
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all 64 lines))))
(def plain-lines (vec (map (fn [i] (str "station-" (mod i 7) ";" (if (= 0 (mod i 5)) "-" "") (mod i 13) "." (mod i 10))) (range 500))))
(def want (s1-serial plain-lines))
(str "A-defn equal=" (= want (s1-site plain-lines)) " n=" (count want))
(str "A-prime equal=" (= want stats) " n=" (count stats))
(str "caps=" (some? fold-chunk__f6cap) " lines-kind=" (vs.core/file-range? lines) " text-deferred=" (vs.core/deferred-text? text))
(str "sample=" (get stats "station-3") " want=" (get want "station-3"))
