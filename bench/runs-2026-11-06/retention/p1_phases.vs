;; Retention probe 1: vanilla_1brc.vs, its forms unchanged, with a memstat line after each phase.
;; Each line: regions claimed, class 15 allocated bytes, live blocks per class 0-14, live bytes (classes 0-14 + c15).
;;   wasmtime run ... --dir DATA::/ p1_phases.wasm /r100000.txt 250000
(ns p1-phases
  (:require [clojure.string :as str] [vs.memstat :as m]))

(defn snap [tag]
  (let [c (m/classes) bs (m/block-sizes) live (:live c) c15 (m/c15)
        lb (reduce + 0 (map * (take 15 live) (take 15 bs)))]
    (println "SNAP" tag "regions" (vs.core/rt-region-ctr) "c15-bytes" (nth c15 2) "c15-retired" (nth c15 13)
             "live-bytes" (+ lb (nth c15 2)) "live" (take 15 live))))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(println "SIZES" (m/block-sizes))
(snap "start")

(defn parse-tenths [s]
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

(def text (slurp file))
(snap "slurp")
(def lines (str/split-lines text))
(snap "split")
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines))))
(snap "fold")
(println "stations" (count stats) "rows" (reduce + 0 (map #(nth % 3) (vals stats))))
(println "TALLY" (m/tally))
(println "EPOCH" (m/epoch))
(snap "end")
