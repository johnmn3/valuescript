;; race-nk flat U4b: r7/sem/flatsem.vs with the station value a Stats RECORD (vanilla_record.vs's shape), each (nth s J)
;; its field read, and two lines more (D: one row whole as the record; E: the map's hash and printing). Its twin
;; flatsem-rec-forced.vs reads the whole map first, so every later read is a HAMT's (U1: no force of a flat def).
;; (The twin keeps flatsem-rec's namespace: a record's type key is "<ns>/Stats", and it prints and hashes by it.)
;; 1BRC — the VANILLA program: what a Clojure programmer writes first. Slurp the file, split it into
;; lines, parse each line, fold chunks into a map of station -> [min sum max count] in integer tenths,
;; merge, format. No arrays, no windows, no threads: partition-all is the chunking, and the compiler
;; is what parallelizes the fold. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is
;; round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_stream.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns flatsem-rec
  (:require [clojure.string :as str]))

(defrecord Stats [mn sm mx ct])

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
    (assoc! acc name (->Stats (min t (:mn s)) (+ (:sm s) t) (max t (:mx s)) (inc (:ct s))))
    (assoc! acc name (->Stats t t t 1))))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name (->Stats (min (:mn s1) (:mn s2)) (+ (:sm s1) (:sm s2)) (max (:mx s1) (:mx s2)) (+ (:ct s1) (:ct s2))))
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
(def early (count (keys stats)))
(def a1 (sort (map (fn [[name s]] (str name "=" (:mn s) "/" (:sm s) "/" (:mx s) "/" (:ct s))) stats)))
(def a2 (mapv (fn [[k v]] k) stats))
(def a3 (reduce + 0 (map #(:ct %) (vals stats))))
(def a4 (reduce (fn [acc v] (if (> (count acc) 5) (reduced acc) (conj acc (:mn v)))) [] (vals stats)))
(def a5 (count stats))
(def a6 [(get stats (first a2)) (get stats "nope") (get stats "nope" :d) (get stats :kw :d)])
(def a7 (mapv (fn [[k v]] (vec (concat [k] (vals v)))) stats))
(def a8 (reduce max -100000 (map #(.-mx %) (vals stats))))
(println "A1" (count a1) (first a1) (last a1))
(println "A2" (count a2) (take 3 a2) (hash a2))
(println "A3" a3 "A4" a4 "A5" a5)
(println "A6" a6)
(println "A7" (count a7) (first a7) (hash a7) "A8" a8)
(def b1 (vec (keys stats)))
(println "B" (= a2 b1) (= (mapv first a7) b1) (hash b1) (count (seq stats)) (pr-str (take 2 stats)))
(println "C" (= stats (into {} (map (fn [[k v]] [k v]) stats))) (= (mapv (fn [r] (vec (vals r))) (vals stats)) (mapv #(vec (rest %)) a7)))
(def r0 (get stats (first a2)))
(println "D" (pr-str r0) (pr-str (class r0)) (record? r0) (instance? Stats r0) (= r0 (->Stats (:mn r0) (:sm r0) (:mx r0) (:ct r0))) (hash r0) (pr-str (seq r0)) (pr-str (keys r0)) (pr-str (assoc r0 :mn 0)) (pr-str (into {} r0)) (get r0 :sm) (.-ct r0))
(println "E" (hash stats) (count (str stats)) (pr-str (take 2 (vals stats))))
