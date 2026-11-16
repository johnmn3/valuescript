;; Retention probe 2: vanilla's fold taken apart. One experiment per run (arg 2), over the lines of arg 1.
;; Each SNAP line: regions claimed, live bytes, live blocks per class 0-14, then total (live+free) blocks per class.
;;   wasmtime run ... --dir DATA::/ p2_parts.wasm /r100000.txt <exp>
(ns p2-parts
  (:require [clojure.string :as str] [vs.memstat :as m]))

(defn snap [tag]
  (let [c (m/classes) bs (m/block-sizes) live (:live c) c15 (m/c15)
        lb (reduce + 0 (map * (take 15 live) (take 15 bs)))]
    (println "SNAP" tag "regions" (vs.core/rt-region-ctr) "live-bytes" (+ lb (nth c15 2))
             "live" (take 15 live) "total" (take 15 (:total c)))))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def exp (second args))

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

(def lines (str/split-lines (slurp file)))
(def n (count lines))
(snap "split")

(def result
  (case exp
    ;; A: the lazy (map parse-line lines) walked by reduce with a counting step: parse + lazy-seq, no map
    "map-count" (reduce (fn [k _] (inc k)) 0 (map parse-line lines))
    ;; B: the lazy seq over lines alone, counting step: lazy-seq cells only, no parse
    "map-identity" (reduce (fn [k _] (inc k)) 0 (map identity lines))
    ;; C: parse-line in a loop over the vector by index, no lazy seq, result dropped
    "parse-loop" (loop [i 0 k 0] (if (< i n) (do (parse-line (nth lines i)) (recur (inc i) (inc k))) k))
    ;; D: add-row on a transient over pre-made rows by index (no lazy seq): the assoc! store path
    "assoc-loop" (count (persistent! (loop [i 0 acc (transient {})]
                                       (if (< i n)
                                         (recur (inc i) (add-row acc ["Assab" i]))
                                         acc))))
    ;; E: reduce over the vector itself (no lazy seq) with add-row of parse-line
    "reduce-vec" (count (persistent! (reduce (fn [acc l] (add-row acc (parse-line l))) (transient {}) lines)))
    ;; F: vanilla's fold-chunk, one chunk, no pmap/partition
    "fold-chunk" (count (fold-chunk lines))
    ;; G: vanilla's pmap over partition-all, as the program
    "pmap" (count (reduce (fn [a b] (merge a b)) {} (pmap fold-chunk (partition-all 250000 lines))))
    ;; H: a persistent-map assoc loop (no transient), same key
    "passoc-loop" (count (loop [i 0 acc {}] (if (< i n) (recur (inc i) (assoc acc "Assab" [i i i 1])) acc)))
    ;; I: a vector alloc per iteration, dropped (the [name t] vector shape)
    "vec-loop" (loop [i 0 k 0] (if (< i n) (do [(nth lines i) i] (recur (inc i) (inc k))) k))
    ;; J: subs per iteration, dropped
    "subs-loop" (loop [i 0 k 0] (if (< i n) (do (subs (nth lines i) 0 3) (recur (inc i) (inc k))) k))
    0))
(snap exp)
(println "RESULT" exp n result)
(println "TALLY" (:counters (m/tally)) "EPOCH" (m/epoch))
