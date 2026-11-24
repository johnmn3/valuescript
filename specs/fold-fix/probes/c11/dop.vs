(ns dop
  (:require [clojure.string :as str] [vs.memstat :as ms]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))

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

(defn add-get-only [acc [name t]]
  (if-let [s (get acc name)] acc (assoc! acc name t)))

(defn add-assoc-scalar [acc [name t]]
  (assoc! acc name t))

(defn add-nothing [acc [name t]] acc)

(defn pl-t7 [line] (let [i (str/index-of line ";")] [(subs line 0 i) 7]))
(defn pl-int [line] (let [i (str/index-of line ";")] [(subs line 0 i) (int (parse-tenths (subs line (inc i))))]))
(defn pl-str [line] (let [i (str/index-of line ";")] [(str (subs line 0 i)) (parse-tenths (subs line (inc i)))]))
(defn fold-t7 [lines] (persistent! (reduce add-row (transient {}) (map pl-t7 lines))))
(defn fold-int [lines] (persistent! (reduce add-row (transient {}) (map pl-int lines))))
(defn fold-str [lines] (persistent! (reduce add-row (transient {}) (map pl-str lines))))
(defn probe-door [l] (let [r (parse-line l)] [(vs.core/rt-int32? (nth r 1)) (string? (nth r 0)) (vs.core/rt-nkind (nth r 1))]))
(defn fold-full [lines] (persistent! (reduce add-row (transient {}) (map parse-line lines))))
(defn fold-get [lines] (persistent! (reduce add-get-only (transient {}) (map parse-line lines))))
(defn fold-assoc [lines] (persistent! (reduce add-assoc-scalar (transient {}) (map parse-line lines))))
(defn fold-parse [lines] (persistent! (reduce add-nothing (transient {}) (map parse-line lines))))

(defn lap [label n t0]
  (let [l (ms/lap!) ab (ms/lap-bytes l) a (nth ab 0) us (quot (- (System/nanoTime) t0) 1000)]
    (println label "B/row" (quot a n) "ns/row" (quot (* 1000 us) n) "allocs" (subvec l 0 16))))

(def lines (str/split-lines (slurp file)))
(def chunks (vec (partition-all 20000 lines)))
(def c0 (nth chunks 1))
(def m (count c0))
(ms/lap!)
(println "door" (frequencies (map probe-door c0)))
(dotimes [k 1]
  (let [t (System/nanoTime)] (fold-parse c0) (lap "fold-parse" m t))
  (let [t (System/nanoTime)] (fold-get c0) (lap "fold-get" m t))
  (let [t (System/nanoTime)] (fold-assoc c0) (lap "fold-assoc-scalar" m t))
  (let [t (System/nanoTime)] (fold-full c0) (lap "fold-full" m t))
  (let [t (System/nanoTime)] (fold-t7 c0) (lap "fold-t7" m t))
  (let [t (System/nanoTime)] (fold-int c0) (lap "fold-int" m t))
  (let [t (System/nanoTime)] (fold-str c0) (lap "fold-str" m t)))
