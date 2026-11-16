;; 1BRC — the VANILLA program (perf-1brc-vanilla, 2026-10-25): what a Clojure programmer writes first. Slurp the file,
;; split it into lines, parse each line, fold the rows into a map of station -> [min sum max count] in integer tenths,
;; in parallel with pmap over chunks of lines, merge, format. No arrays, no windows, no SWAR: the runtime's job is to
;; make THIS go as fast as bench_mmap.vs. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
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



(def text (slurp file))
(def lines (str/split-lines text))
(def mode (nth args 2 "fold"))
(def held (vec (partition-all chunk-lines lines)))
(defn csum [ls] (reduce + 0 (map count ls)))
(defn probe-chunk [ls]
  (let [a (csum ls)
        _ (case mode
            "fold" (count (fold-chunk ls))
            "parse" (count (doall (map parse-line ls)))
            "subs" (count (doall (map #(subs % 0 1) ls)))
            "idx" (reduce + 0 (map #(str/index-of % ";") ls))
            "none" 0)
        b (csum ls)]
    [a b]))
(doseq [[i p] (map vector (range) (pmap probe-chunk held))]
  (println "CHUNK" i (pr-str p)))
