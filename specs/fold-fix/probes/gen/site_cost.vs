;; site_cost.vs <file> [<chunk-lines>] — vanilla_main's fold site taken apart by hand into what the direct fold walk's
;; arm A' emits for it, each piece timed: the deferred text forced, the chunks cut from its leaf, then THE SITE'S ENGINE
;; (vs.core/prog-h-fold-site) over them with the program's own merge-stats and fold-chunk. Beside unit_cost.vs (the
;; same units through a plain pmap, then the merges) it says whether the engine's own schedule costs anything.
;; (below: the VANILLA program's text, unchanged, down to its defs)
;; 1BRC — the VANILLA program (perf-1brc-vanilla, 2026-10-25): what a Clojure programmer writes first. Slurp the file,
;; split it into lines, parse each line, fold the rows into a map of station -> [min sum max count] in integer tenths,
;; in parallel with pmap over chunks of lines, merge, format. No arrays, no windows, no SWAR: the runtime's job is to
;; make THIS go as fast as bench_mmap.vs. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns site-cost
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
(def n-lines (if (= chunk-lines 250000) 20000 chunk-lines))
(def t0 (System/nanoTime))
(def text (slurp file))
(def t1 (System/nanoTime))
(def n-chars (count text))
(def t2 (System/nanoTime))
(def cs (vs.core/prog-h-fold-line-chunks text n-lines))
(def n-chunks (count cs))
(def t3 (System/nanoTime))
(def stats (vs.core/prog-h-fold-site merge-stats fold-chunk cs {} (fn [] nil)))
(def t4 (System/nanoTime))
(def stats2 (reduce merge-stats {} (pmap fold-chunk cs)))
(def t5 (System/nanoTime))
(def parts (doall (pmap fold-chunk cs)))
(def t6 (System/nanoTime))
(def stats3 (reduce merge-stats {} parts))
(def t7 (System/nanoTime))
(def stats4 (reduce (fn [a b] (merge-with (fn [x y] [(min (nth x 0) (nth y 0)) (+ (nth x 1) (nth y 1)) (max (nth x 2) (nth y 2)) (+ (nth x 3) (nth y 3))]) a b)) {} parts))
(def t8 (System/nanoTime))
(println "SITE chunks" n-chunks "slurp-ms" (ms t0 t1) "force-ms" (ms t1 t2) "cut-ms" (ms t2 t3) "engine-ms" (ms t3 t4)
         "written-ms" (ms t4 t5) "pmap-all-ms" (ms t5 t6) "merges-ms" (ms t6 t7) "merge-with-ms" (ms t7 t8)
         "stations" (count stats) "same" (= stats stats2 stats3 stats4) "rows" (reduce + 0 (map #(nth % 3) (vals stats))) "chars" n-chars)
