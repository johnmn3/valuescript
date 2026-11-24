(ns scale
  (:require [clojure.string :as str]))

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

(defn spin [k] (loop [i 0 a 0] (if (< i 3000000) (recur (inc i) (+ a (bit-and i k))) a)))

(def lines (vec (str/split-lines (slurp file))))
(def chunks (vec (partition-all 62500 lines)))

(def t (System/nanoTime))
(def s1 (doall (map spin (range 8))))
(println "spin serial ms" (quot (- (System/nanoTime) t) 1000000))
(def t (System/nanoTime))
(def s2 (doall (pmap spin (range 8))))
(println "spin pmap ms" (quot (- (System/nanoTime) t) 1000000))
(def t (System/nanoTime))
(def f1 (doall (map fold-chunk chunks)))
(println "fold serial ms" (quot (- (System/nanoTime) t) 1000000))
(def t (System/nanoTime))
(def f2 (doall (pmap fold-chunk chunks)))
(println "fold pmap ms" (quot (- (System/nanoTime) t) 1000000))
(println "check" (= s1 s2) (= (map count f1) (map count f2)) "PAR spawned" (js/kr.par_spawned))
