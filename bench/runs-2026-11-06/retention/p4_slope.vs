;; Retention probe 4: the slope INSIDE one top-level form. A step fn snaps every 10,000 elements, so the live and
;; claimed growth per element is read while the form runs (before any toss at the form's end), then after it.
;;   wasmtime run ... --dir DATA::/ p4_slope.wasm /r50000.txt <exp>
(ns p4-slope
  (:require [clojure.string :as str] [vs.memstat :as m]))

(defn snap [tag]
  (let [c (m/classes) bs (m/block-sizes) live (:live c) c15 (m/c15)
        lb (reduce + 0 (map * (take 15 live) (take 15 bs)))]
    (println "SNAP" tag "regions" (vs.core/rt-region-ctr) "live-bytes" (+ lb (nth c15 2))
             "live" (take 15 live) "total" (take 15 (:total c)))))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def exp (second args))

(defn pair [l] [l 1])
;; vanilla_1brc.vs's parse-tenths and parse-line, verbatim
(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn step [k _] (when (zero? (rem k 10000)) (snap (str "in-" k))) (inc k))
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
(defn add-row-snap [acc row]
  (let [k (count (persistent! (transient {})))] nil)
  (add-row acc row))

(def lines (str/split-lines (slurp file)))
(snap "split")
(def result
  (case exp
    "map-pair" (reduce step 0 (map pair lines))
    "map-parse" (reduce step 0 (map parse-line lines))
    "vec-step" (reduce (fn [k l] (pair l) (step k l)) 0 lines)
    "map-one" (reduce step 0 (map (fn [l] 1) lines))
    "seq-vec" (reduce step 0 (seq lines))
    ;; the fold's map store alone, rows made eagerly per element (no lazy seq), with a row counter snapping
    "assoc-vec" (let [n (count lines)]
                  (loop [i 0 acc (transient {})]
                    (if (< i n)
                      (do (when (zero? (rem i 10000)) (snap (str "in-" i)))
                          (recur (inc i) (add-row acc (parse-line (nth lines i)))))
                      (count (persistent! acc)))))
    0))
(snap (str "after-" exp))
(def again (count lines))
(snap "next-form")
(println "RESULT" exp result)
