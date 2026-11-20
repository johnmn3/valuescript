;; 1BRC — the VANILLA program (perf-1brc-vanilla, 2026-10-25): what a Clojure programmer writes first. Slurp the file,
;; split it into lines, parse each line, fold the rows into a map of station -> [min sum max count] in integer tenths,
;; in parallel with pmap over chunks of lines, merge, format. No arrays, no windows, no SWAR: the runtime's job is to
;; make THIS go as fast as bench_mmap.vs. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-1brc
  (:require [clojure.string :as str]))
(def e0 (System/currentTimeMillis))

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
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines))))
(def t-fold (System/nanoTime))
(def t-a (System/nanoTime))
(def es (doall (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats)))
(def t-b (System/nanoTime))
(def entries (sort es))
(def t-c (System/nanoTime))
(def outs (str "{" (str/join ", " entries) "}"))
(def t-d (System/nanoTime))
(println outs)
(println (str "stations=" (count entries)))
(def t-e (System/nanoTime))
(println "PROF e0" e0 "first->t0-ms" (quot (- t0 0) 1) "slurp" (quot (- t-slurp t0) 1000) "split" (quot (- t-split t-slurp) 1000) "fold" (quot (- t-fold t-split) 1000)
  "gap" (quot (- t-a t-fold) 1000) "strs" (quot (- t-b t-a) 1000) "sort" (quot (- t-c t-b) 1000) "join" (quot (- t-d t-c) 1000) "print" (quot (- t-e t-d) 1000) "elast" (System/currentTimeMillis))
