;; THE SCALING FOLD (perf-1brc-vanilla, 2026-10-25): the vanilla 1BRC fold over rows the program generates itself —
;; no file, no slurp — `pmap` of a transient fold over `partition-all` chunks of lines, as vs/bench/1brc/vanilla_1brc.vs
;; folds them. scripts/check-scaling runs it serial (plain wasmtime) and at N workers (vs-mesh) and holds the wall ratio
;; to the invariant it is given. Prints `SCALING rows <n> fold-ms <ms> stations <k> checksum <sum>` — the checksum is
;; the sum of every station's count and sum in tenths, equal in every run or the row is wrong before it is slow.
;;   args: <rows> [<chunk-lines>]
(ns scaling-fold (:require [clojure.string :as str]))
(def args (filter #(not= "--" %) *command-line-args*))
(def rows (if-let [a (first args)] (parse-long a) 100000))
(def chunk-lines (if-let [a (second args)] (parse-long a) 12500))
;; a station name and a temperature a row, from a multiplicative generator (every product under 2^53)
(def stations (mapv #(str "Station" %) (range 128)))
(defn gen-lines [from n]
  (loop [i 0 x (+ 7 (* 48271 (inc from))) acc (transient [])]
    (if (< i n)
      (let [x2 (mod (* x 48271) 2147483647)
            t (- (mod x2 1200) 400)]
        (recur (inc i) x2 (conj! acc (str (nth stations (mod x2 128)) ";" (quot t 10) "." (mod (abs t) 10)))))
      (persistent! acc))))
(defn parse-tenths [s]
  (let [neg (= (first s) \-) s (if neg (subs s 1) s) dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
(defn parse-line [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
;; a chunk is [from n]: the task generates its own lines and folds them, so the serial part of a run is the merge and
;; the print alone and the ratio measures the mesh, not a generator on main
(defn fold-chunk [[from n]] (persistent! (reduce add-row (transient {}) (map parse-line (gen-lines from n)))))
(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))
(def chunks (map (fn [k] [(* k chunk-lines) (min chunk-lines (- rows (* k chunk-lines)))]) (range (quot (+ rows (dec chunk-lines)) chunk-lines))))
(def t0 (System/nanoTime))
(def stats (reduce merge-stats {} (pmap fold-chunk chunks)))
(def t1 (System/nanoTime))
(println "SCALING rows" (reduce + 0 (map #(nth % 3) (vals stats)))
         "fold-ms" (quot (- t1 t0) 1000000)
         "stations" (count stats)
         "checksum" (reduce + 0 (map (fn [[_ s]] (+ (nth s 1) (nth s 3))) stats)))
