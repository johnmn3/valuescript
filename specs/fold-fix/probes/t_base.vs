(ns fold-base-test (:require [clojure.string :as str]))
(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(str "pl=" (parse-line "station-1;-2.3"))
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))
(def plain-lines (vec (map (fn [i] (str "station-" (mod i 7) ";" (if (= 0 (mod i 5)) "-" "") (mod i 13) "." (mod i 10))) (range 50))))
(str "n=" (count plain-lines) " first=" (first plain-lines))
(def fc (fold-chunk plain-lines))
(str "fc-count=" (count fc) " s3=" (get fc "station-3"))
(str "direct=" (count (fold-chunk ["a;1.0" "b;2.0" "a;3.5"])))
