;; twin_let.vs — the vanilla 1BRC program with its lets reordered, its vectors destructured instead of read by nth, and
;; the file work done inside one function's let instead of top-level defs. Same computation, same answer.
;; A reworded twin for the generality bar: it must fold at vanilla_main's speed (specs/fold-fix/probes/gen/README.md).
(ns twin-let
  (:require [clojure.string :as str]))

(defn tenths [s]
  (let [dot (str/index-of s ".")
        neg (= \- (first s))
        whole (parse-long (subs s (if neg 1 0) dot))
        frac (parse-long (subs s (inc dot)))
        v (+ frac (* whole 10))]
    (if neg (- v) v)))

(defn parse [line]
  (let [semi (str/index-of line ";")
        t (tenths (subs line (inc semi)))
        station (subs line 0 semi)]
    [station t]))

(defn step [acc row]
  (let [[station t] row
        old (get acc station)]
    (if old
      (let [[lo sum hi n] old]
        (assoc! acc station [(min lo t) (+ sum t) (max hi t) (inc n)]))
      (assoc! acc station [t t t 1]))))

(defn fold-lines [lines]
  (persistent! (reduce step (transient {}) (map parse lines))))

(defn combine [m1 m2]
  (reduce-kv (fn [m station [lo2 sum2 hi2 n2]]
               (let [s1 (get m station)]
                 (if s1
                   (let [[lo1 sum1 hi1 n1] s1]
                     (assoc m station [(min lo1 lo2) (+ sum1 sum2) (max hi1 hi2) (+ n1 n2)]))
                   (assoc m station [lo2 sum2 hi2 n2]))))
             m1 m2))

(defn fmt [v]
  (let [a (if (neg? v) (- v) v)]
    (str (if (neg? v) "-" "") (quot a 10) "." (rem a 10))))

(defn mean [sum n]
  (let [a (if (neg? sum) (- sum) sum) q (quot (+ a (quot n 2)) n)]
    (if (neg? sum) (- q) q)))

(defn run [file chunk-lines phases]
  (let [t0 (System/nanoTime)
        text (slurp file)
        t1 (System/nanoTime)
        lines (str/split-lines text)
        t2 (System/nanoTime)
        stats (reduce combine {} (pmap fold-lines (partition-all chunk-lines lines)))
        t3 (System/nanoTime)
        entries (sort (map (fn [[station [lo sum hi n]]] (str station "=" (fmt lo) "/" (fmt (mean sum n)) "/" (fmt hi))) stats))]
    (println (str "{" (str/join ", " entries) "}"))
    (println (str "stations=" (count entries)))
    (when phases
      (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals stats)))
               "slurp-ms" (quot (- t1 t0) 1000000)
               "split-ms" (quot (- t2 t1) 1000000)
               "fold-ms" (quot (- t3 t2) 1000000)
               "format-ms" (quot (- (System/nanoTime) t3) 1000000)))))

(let [args (filter #(not= "--" %) *command-line-args*)]
  (run (first args) (or (parse-long (second args)) 250000) (= "phases" (nth args 2 nil))))
