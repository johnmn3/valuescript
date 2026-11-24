(ns vanilla-1brc
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

(defn parse-tenths
  "\"-12.3\" -> -123, as an integer (the file's temperatures have exactly one decimal)"
  [s]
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

(defn fmt-tenths [v]
  (let [neg (neg? v) a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

(def t0 (System/nanoTime))
(def lines (str/split-lines "Abha;-1.5\nAbha;2.5\nBern;3.0"))
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all 2 lines))))
(println (pr-str [:STATS stats]))
(def tb (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0))
(println (pr-str [:TAB tb]))
(println (pr-str [:ADD (if tb [(add-row__agg tb "Abha" -15) (add-row__agg tb "Abha" 20) (add-row__agg tb "Bern" 3)] :no-tab)]))
(println (pr-str [:INT32 (vs.core/rt-int32? -15) (vs.core/rt-int32? (parse-tenths "-1.5")) (vs.core/rt-int32? 20)]))
(println (pr-str [:CAP (identical? (deref (var add-row)) add-row__aggcap)]))
(println (pr-str [:FOLD (fold-chunk ["Abha;-1.5" "Abha;2.5" "Bern;3.0"])]))
