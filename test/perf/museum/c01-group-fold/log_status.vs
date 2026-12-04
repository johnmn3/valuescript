(ns museum.log-status
  (:require [clojure.string :as str]))
;; c01 group-by fold, not 1BRC: access-log lines folded per HTTP status (count, bytes) and per path (hits) with
;; group-by-free reduce + merge-with at the end.
;; args: <input-file>

(defn parse-log [line]
  (let [parts (str/split line #" ")]
    [(subs (nth parts 4) 1) (nth parts 5) (parse-long (nth parts 7)) (parse-long (nth parts 8))]))

(defn add-hit [[by-status by-path] [_method path status bytes]]
  [(update by-status status (fn [[n b]] [(inc (or n 0)) (+ (or b 0) bytes)]))
   (update by-path path (fnil inc 0))])

(defn run [file]
  (let [lines (str/split-lines (slurp file))
        halves (split-at (quot (count lines) 2) lines)
        folds (map #(reduce add-hit [{} {}] (map parse-log %)) halves)]
    [(count lines) [(apply merge-with (fn [[n1 b1] [n2 b2]] [(+ n1 n2) (+ b1 b2)]) (map first folds))
                    (apply merge-with + (map second folds))]]))

(defn report [[by-status by-path]]
  (doseq [[s [n b]] (sort-by key by-status)]
    (println s n b))
  (doseq [[p n] (take 5 (sort-by (fn [[p n]] [(- n) p]) by-path))]
    (println "path" p n)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[[units acc] allocs ns] (measure #(run (first *command-line-args*)))]
  (report acc)
  (println "#museum units" units "allocs" allocs "ns" ns))
