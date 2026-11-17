;; 1BRC — the VANILLA program: what a Clojure programmer writes first. Slurp the file, split it into
;; lines, parse each line, fold chunks into a map of station -> [min sum max count] in integer tenths,
;; merge, format. No arrays, no windows, no threads: partition-all is the chunking, and the compiler
;; is what parallelizes the fold. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is
;; round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_stream.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns flatsem-forced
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
(def text (slurp file))
(def t-slurp (System/nanoTime))
(def lines (str/split-lines text))
(def t-split (System/nanoTime))
(def stats (reduce merge-stats {} (map fold-chunk (partition-all chunk-lines lines))))
(def early (count (keys stats)))
(def a1 (sort (map (fn [[name s]] (str name "=" (nth s 0) "/" (nth s 1) "/" (nth s 2) "/" (nth s 3))) stats)))
(def a2 (mapv (fn [[k v]] k) stats))
(def a3 (reduce + 0 (map #(nth % 3) (vals stats))))
(def a4 (reduce (fn [acc v] (if (> (count acc) 5) (reduced acc) (conj acc (nth v 0)))) [] (vals stats)))
(def a5 (count stats))
(def a6 [(get stats (first a2)) (get stats "nope") (get stats "nope" :d) (get stats :kw :d)])
(def a7 (mapv (fn [[k v]] (vec (concat [k] v))) stats))
(def a8 (reduce max -100000 (map #(nth % 2) (vals stats))))
(println "A1" (count a1) (first a1) (last a1))
(println "A2" (count a2) (take 3 a2) (hash a2))
(println "A3" a3 "A4" a4 "A5" a5)
(println "A6" a6)
(println "A7" (count a7) (first a7) (hash a7) "A8" a8)
(def b1 (vec (keys stats)))
(println "B" (= a2 b1) (= (mapv first a7) b1) (hash b1) (count (seq stats)) (pr-str (take 2 stats)))
(println "C" (= stats (into {} (map (fn [[k v]] [k v]) stats))) (= (vec (vals stats)) (mapv #(vec (rest %)) a7)))
