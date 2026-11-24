;; unit_cost.vs <file> [<chunk-lines>] — vanilla_main's own functions, its fold taken apart: the cut, the units one
;; after another on the caller, the same units through pmap, and the merges — ms each. Where the general path's fold
;; goes once the cut is fast.
;; (below: the VANILLA program's text, unchanged, down to its defs)
;; 1BRC — the VANILLA program (perf-1brc-vanilla, 2026-10-25): what a Clojure programmer writes first. Slurp the file,
;; split it into lines, parse each line, fold the rows into a map of station -> [min sum max count] in integer tenths,
;; in parallel with pmap over chunks of lines, merge, format. No arrays, no windows, no SWAR: the runtime's job is to
;; make THIS go as fast as bench_mmap.vs. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns unit-cost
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

(defn ms [a b] (quot (- b a) 1000000))
(def text (slurp file))
(def n-lines (if (= chunk-lines 250000) 20000 chunk-lines))
(def t0 (System/nanoTime))
(def chunks (vs.core/prog-h-fold-line-chunks text n-lines))
(def n-chunks (count chunks))
(def t1 (System/nanoTime))
(def one (fold-chunk (first chunks)))
(def t2 (System/nanoTime))
(def partials (mapv fold-chunk chunks))
(def t3 (System/nanoTime))
(def merged (reduce merge-stats {} partials))
(def t4 (System/nanoTime))
(def par (doall (pmap fold-chunk chunks)))
(def t5 (System/nanoTime))
(def merged2 (reduce merge-stats {} par))
(def t6 (System/nanoTime))
(println "UNIT chunks" n-chunks "cut-ms" (ms t0 t1) "first-unit-ms" (ms t1 t2) "units-serial-ms" (ms t2 t3)
         "merges-ms" (ms t3 t4) "units-pmap-ms" (ms t4 t5) "merges2-ms" (ms t5 t6)
         "stations" (count merged) "same" (= merged merged2) "rows" (reduce + 0 (map #(nth % 3) (vals merged))))
