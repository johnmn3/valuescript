;; 1BRC — the VANILLA program: what a Clojure programmer writes first. Slurp the file, split it into
;; lines, parse each line, fold chunks into a map of station -> [min sum max count] in integer tenths,
;; merge, format. No arrays, no windows, no threads: partition-all is the chunking, and the compiler
;; is what parallelizes the fold. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is
;; round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_stream.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns dz
  (:require [clojure.string :as str]))

(def mode (nth (filter #(not= "--" %) *command-line-args*) 3 "none"))
;; read the deferred vars ONLY through run-time lookups, from fns defined above them (no later form names them)
(defn via-eval [] (eval (symbol "dz" "lines")))
(defn via-resolve [] @(resolve (symbol "dz" "lines")))
(defn via-var-get [] (var-get (ns-resolve (find-ns (symbol "dz")) (symbol "text"))))
(defn via-interns [] @(get (ns-interns (symbol "dz")) (symbol "lines")))
(defn look [x] [(str (type x)) (cond (string? x) (count x) (vector? x) (count x) :else :neither)])
(defn report []
  (cond (= mode "eval") (println "PROBE eval lines ->" (look (via-eval)))
        (= mode "resolve") (println "PROBE resolve lines ->" (look (via-resolve)))
        (= mode "var-get") (println "PROBE var-get text ->" (look (via-var-get)))
        (= mode "interns") (println "PROBE ns-interns lines ->" (look (via-interns)))
        :else (println "PROBE none")))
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
(def t-fold (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))

(report)
