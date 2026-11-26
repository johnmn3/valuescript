(ns museum.brc-thread
  (:require [clojure.string :as str]))
;; c01 group-by fold, THREADED spelling of brc_plain: (->> lines (map parse-line)
;; (reduce add-row {})) -- the same computation, written as the chain profile B's
;; walk claims. Proof probe for B-1 (transduce-direct through the walk).
;; args: <input-file>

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
  (if-let [[mn sum mx n] (get acc name)]
    (assoc acc name [(min mn t) (+ sum t) (max mx t) (inc n)])
    (assoc acc name [t t t 1])))

(defn fmt-tenths [v]
  (let [a (Math/abs (long v))]
    (str (if (neg? v) "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [q (quot (+ (Math/abs (long a)) (quot b 2)) b)]
    (if (neg? a) (- q) q)))

(defn run [file]
  (let [lines (str/split-lines (slurp file))]
    [(count lines) (->> lines (map parse-line) (reduce add-row {}))]))

(defn report [stats]
  (println (str "{" (str/join ", " (for [[k [mn sum mx n]] (sort-by key stats)]
                                     (str k "=" (fmt-tenths mn) "/" (fmt-tenths (round-div sum n)) "/" (fmt-tenths mx))))
                "}"))
  (println "stations=" (count stats)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[[units stats] allocs ns] (measure #(run (first *command-line-args*)))]
  (report stats)
  (println "#museum units" units "allocs" allocs "ns" ns))
