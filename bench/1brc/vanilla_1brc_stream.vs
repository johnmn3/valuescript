;; 1BRC — the VANILLA program, STREAMING (perf-1brc-vanilla, 2026-10-25): vanilla_1brc.vs's parse, fold, merge and
;; format rows verbatim, over `(line-seq *in*)` with the file on stdin instead of slurp + split-lines — the other thing
;; a Clojure programmer writes first, for a file that does not fit in memory. Output byte-identical to the reference.
;;
;;   vs-mesh vanilla_1brc_stream.threads.wasm --workers N -- [<chunk-lines> [phases]] < <file>
(ns vanilla-1brc-stream
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def chunk-lines (or (parse-long (first args)) 25000))
(def phases (= "phases" (nth args 1 nil)))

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
;; the lines stream from stdin: `line-seq` over *in* reads fd 0 a chunk at a time and keeps only what it read ahead;
;; nothing holds the seq's head, so the input never sits in the slab whole
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines (line-seq *in*)))))
(def t-fold (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals stats)))
           "fold-ms" (quot (- t-fold t0) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))
