;; vanilla_phases_lap.vs — vanilla_1brc.vs with a vs.memstat lap around each phase: WHERE the run's blocks are allocated and
;; freed (u1/RESULT.md: the format phase grows with the rows — 45 ms at 1k, 273 at 500k, 2,123 at 5M over ~407 entries —
;; which this attributes: the fold's deferred frees, or the format's own work). Everything else is vanilla's text.
;;   wasmtime run … --dir <data>::/ vanilla_phases_lap.wasm /v500k.txt 250000
(ns vanilla-phases-lap
  (:require [clojure.string :as str] [vs.memstat :as m]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))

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
(defn fmt-tenths [v]
  (let [neg (neg? v) a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))
(defn round-div [a b]
  (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

(defn phase [label t0]
  (let [ab (m/lap-bytes (m/lap!)) t (quot (- (System/nanoTime) t0) 1000000)]
    (println (str "PHASE " label " ms=" t " alloc=" (nth ab 0) " freed=" (nth ab 1) " pages=" (:pages (m/snapshot))))))

(m/lap!)
(def t0 (System/nanoTime))
(def text (slurp file))
(phase "slurp" t0)
(def t1 (System/nanoTime))
(def lines (str/split-lines text))
(phase "split" t1)
(def t2 (System/nanoTime))
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines))))
(phase "fold" t2)
(def t3 (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats)))
(def out (str "{" (str/join ", " entries) "}"))
(phase "format" t3)
(println (str "stations=" (count entries)))
(def t4 (System/nanoTime))
(println (count out))
(phase "print" t4)
(println "DONE")
