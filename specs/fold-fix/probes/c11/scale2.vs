(ns scale2
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def n (parse-long (second args)))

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

(def lines (str/split-lines (slurp file)))
(def t (System/nanoTime))
(def f2 (doall (pmap fold-chunk (partition-all n lines))))
(println "doall-pmap ms" (quot (- (System/nanoTime) t) 1000000) "PAR" (js/kr.par_spawned))
(def t (System/nanoTime))
(def f3 (reduce merge-stats {} (pmap fold-chunk (partition-all n lines))))
(println "reduce-merge-pmap ms" (quot (- (System/nanoTime) t) 1000000) "PAR" (js/kr.par_spawned))
(def t (System/nanoTime))
(def f4 (reduce merge-stats {} f2))
(println "merge-only ms" (quot (- (System/nanoTime) t) 1000000) (count f3) (count f4))
