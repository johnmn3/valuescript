;; 1BRC — the VANILLA program with a RECORD value (race-nk flat U4b): specs/fold-fix/probes/vanilla_stream.vs with the
;; station value a `Stats` record instead of a [min sum max count] vector, and every (nth s J) spelled (:field s).
;; Output byte-identical to the reference (cfast): `{name=min/mean/max, ...}` sorted as strings, then `stations=N`.
;;
;;   vs mesh vanilla_record.vs --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-1brc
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
(def t-fold (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (:mn s)) "/" (fmt-tenths (round-div (:sm s) (:ct s))) "/" (fmt-tenths (:mx s)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(:ct %) (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))
