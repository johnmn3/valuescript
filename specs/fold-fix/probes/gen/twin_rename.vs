;; twin_rename.vs — vanilla_main.vs with every function and local renamed; the shapes and the order are the same.
;; A reworded twin for the generality bar: it must fold at vanilla_main's speed (specs/fold-fix/probes/gen/README.md).
(ns twin-rename
  (:require [clojure.string :as str]))

(def argv (filter #(not= "--" %) *command-line-args*))
(def path (first argv))
(def per-chunk (or (parse-long (second argv)) 250000))
(def timed (= "phases" (nth argv 2 nil)))

(defn deci [txt]
  (let [minus (= (first txt) \-)
        txt (if minus (subs txt 1) txt)
        pt (str/index-of txt ".")
        n (+ (* 10 (parse-long (subs txt 0 pt))) (parse-long (subs txt (inc pt))))]
    (if minus (- n) n)))

(defn row-of [ln]
  (let [k (str/index-of ln ";")]
    [(subs ln 0 k) (deci (subs ln (inc k)))]))

(defn tally [table [city d]]
  (if-let [cur (get table city)]
    (assoc! table city [(min d (nth cur 0)) (+ (nth cur 1) d) (max d (nth cur 2)) (inc (nth cur 3))])
    (assoc! table city [d d d 1])))

(defn tally-all [rows]
  (persistent! (reduce tally (transient {}) (map row-of rows))))

(defn join-tables [a b]
  (reduce-kv (fn [acc city y]
               (if-let [x (get acc city)]
                 (assoc acc city [(min (nth x 0) (nth y 0)) (+ (nth x 1) (nth y 1)) (max (nth x 2) (nth y 2)) (+ (nth x 3) (nth y 3))])
                 (assoc acc city y)))
             a b))

(defn show-deci [v]
  (let [minus (neg? v) a (if minus (- v) v)]
    (str (if minus "-" "") (quot a 10) "." (rem a 10))))

(defn div-round [a b]
  (let [minus (neg? a) a (if minus (- a) a) q (quot (+ a (quot b 2)) b)]
    (if minus (- q) q)))

(def c0 (System/nanoTime))
(def body (slurp path))
(def c1 (System/nanoTime))
(def rows (str/split-lines body))
(def c2 (System/nanoTime))
(def table (reduce join-tables {} (pmap tally-all (partition-all per-chunk rows))))
(def c3 (System/nanoTime))
(def out (sort (map (fn [[city s]] (str city "=" (show-deci (nth s 0)) "/" (show-deci (div-round (nth s 1) (nth s 3))) "/" (show-deci (nth s 2)))) table)))
(println (str "{" (str/join ", " out) "}"))
(println (str "stations=" (count out)))
(when timed
  (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals table)))
           "slurp-ms" (quot (- c1 c0) 1000000)
           "split-ms" (quot (- c2 c1) 1000000)
           "fold-ms" (quot (- c3 c2) 1000000)
           "format-ms" (quot (- (System/nanoTime) c3) 1000000)))
