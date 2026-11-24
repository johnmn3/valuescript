;; 1BRC rows, one [min max sum count] carried across every row as loop state (the idiomatic loop/recur form):
;; the per-row stats vector SBV removes. Plain Clojure; prints the stats, the fold's allocs and ms.
(ns sbv-d-rowstats
  (:require [clojure.string :as str]))
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
(defn temp-of [line] (parse-tenths (subs line (inc (str/index-of line ";")))))
(defn stats [lines]
  (loop [[mn mx sum n] [Long/MAX_VALUE Long/MIN_VALUE 0 0] ls (seq lines)]
    (if ls
      (let [t (temp-of (first ls))]
        (recur [(min mn t) (max mx t) (+ sum t) (inc n)] (next ls)))
      [mn mx sum n])))
(def lines (str/split-lines (slurp file)))
(def _arm (vs.core/start-alloc-tracking))
(def t0 (System/nanoTime))
(def r (stats lines))
(def t1 (System/nanoTime))
(def allocs (reduce + (map :allocs (vs.core/stop-alloc-tracking))))
(println "ROWSTATS" (pr-str r) "rows" (count lines) "allocs" allocs "fold-ms" (quot (- t1 t0) 1000000))
