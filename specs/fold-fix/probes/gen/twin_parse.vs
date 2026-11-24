;; twin_parse.vs — the vanilla 1BRC program with an equivalent but differently spelled parse and accumulator: the line
;; is cut at its LAST ';', the temperature is read digit by digit (no index-of ".", no parse-long), the per-station
;; value is a map {:lo :sum :hi :n} updated with update / fnil, and the merge is merge-with. Same answer.
;; A reworded twin for the generality bar: it must fold at vanilla_main's speed (specs/fold-fix/probes/gen/README.md).
(ns twin-parse
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

(defn digits->tenths
  "the temperature text as integer tenths: every digit accumulated, the '.' skipped, a leading '-' negating"
  [s]
  (loop [i 0 acc 0 neg false]
    (if (< i (count s))
      (let [c (nth s i)]
        (cond (= c \-) (recur (inc i) acc true)
              (= c \.) (recur (inc i) acc neg)
              :else (recur (inc i) (+ (* 10 acc) (- (int c) 48)) neg)))
      (if neg (- acc) acc))))

(defn parse-row [line]
  (let [cut (str/last-index-of line ";")]
    {:station (subs line 0 cut) :t (digits->tenths (subs line (inc cut)))}))

(defn bump [st t]
  {:lo (min (:lo st) t) :sum (+ (:sum st) t) :hi (max (:hi st) t) :n (inc (:n st))})

(defn add-row [acc {:keys [station t]}]
  (let [st (get acc station)]
    (assoc! acc station (if st (bump st t) {:lo t :sum t :hi t :n 1}))))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-row lines))))

(defn merge-one [a b]
  {:lo (min (:lo a) (:lo b)) :sum (+ (:sum a) (:sum b)) :hi (max (:hi a) (:hi b)) :n (+ (:n a) (:n b))})

(defn merge-stats [m1 m2] (merge-with merge-one m1 m2))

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
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines))))
(def t-fold (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (:lo s)) "/" (fmt-tenths (round-div (:sum s) (:n s))) "/" (fmt-tenths (:hi s)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map :n (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))
