(ns museum.csv-project
  (:require [clojure.string :as str]))
;; c02 disk -> disk: slurp a CSV, filter, project and format each kept row, spit the result. A ->> chain end to end.
;; args: <input-file> <output-file>

(defn parse-sale [line]
  (let [[region product qty cents] (str/split line #",")]
    [region product (parse-long qty) (parse-long cents)]))

(defn dollars [cents]
  (str (quot cents 100) "." (format "%02d" (rem cents 100))))

(defn run [in out]
  (let [rows (->> (slurp in)
                  str/split-lines
                  (map parse-sale))
        kept (->> rows
                  (filter (fn [[_ _ qty _]] (> qty 6)))
                  (map (fn [[region product qty cents]] (str product "\t" region "\t" (dollars (* qty cents)) "\n"))))]
    (spit out (apply str kept))
    (count rows)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[in out] *command-line-args*
      [units allocs ns] (measure #(run in out))]
  (println "rows" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
