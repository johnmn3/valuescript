;; lane A2 probe: the aggregation loop's LINE arm against its vector arm, one chunk of 20,000 rows, B/row and ns/row
;; (vs.memstat laps), answers compared. Run: vs mesh lr1.vs --workers 1 -- <file>
(ns lr2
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

(defn fold-chunk [lines] (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn lap [label n t0]
  (let [l (ms/lap!) ab (ms/lap-bytes l) a (nth ab 0) us (quot (- (System/nanoTime) t0) 1000)]
    (println label "B/row" (quot a n) "ns/row" (quot (* 1000 us) n) "classes" (subvec l 0 16))))

(def text (slurp file))
(def lrs (vs.core/prog-h-fold-line-chunks text 20000))
(def l1 (nth lrs 1))
(def v1 (vec (nth (partition-all 20000 (str/split-lines text)) 1)))
(def m (count v1))
(println "chunks" (count lrs) "rows" m "line-range?" (vs.core/line-range? l1))
(ms/lap!)
(dotimes [k 1]
  (let [t (System/nanoTime) a (fold-chunk v1)] (lap "vector" m t)
    (let [t (System/nanoTime) b (fold-chunk l1)] (lap "lines " m t) (println "equal" (= a b) (count a)))))
