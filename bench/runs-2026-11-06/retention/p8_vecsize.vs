;; Retention probe 8: what one held 2-element vector costs, by how it is made. 10,000 of each are held in a
;; vector (built by mapv or a conj loop), and the live-block delta per class is divided by 10,000.
(ns p8-vecsize
  (:require [vs.memstat :as m]))

(defn live [] (vec (take 15 (:live (m/classes)))))
(defn per [tag a b n]
  (println "PER" tag (mapv (fn [x y] (/ (double (- y x)) n)) a b)))

(def n 10000)
(defn pair [l] [l 1])
(defn pair4 [l] [l 1 2 3])
(def strs (mapv (fn [i] (str "name-" i)) (range n)))

(def a0 (live))
(def held-ints (mapv (fn [i] (inc i)) (range n)))
(def a1 (live))
(per "mapv-int" a0 a1 n)

(def b0 (live))
(def held-pair (mapv pair strs))
(def b1 (live))
(per "mapv-pair-fn" b0 b1 n)

(def c0 (live))
(def held-lit (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc [(nth strs i) 1])) acc)))
(def c1 (live))
(per "conj-literal" c0 c1 n)

(def d0 (live))
(def held-vector (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc (vector (nth strs i) 1))) acc)))
(def d1 (live))
(per "conj-vector-fn" d0 d1 n)

(def e0 (live))
(def held-pair4 (mapv pair4 strs))
(def e1 (live))
(per "mapv-pair4" e0 e1 n)

(def f0 (live))
(def held-list (mapv (fn [s] (list s 1)) strs))
(def f1 (live))
(per "mapv-list" f0 f1 n)

(println "SIZES" (m/block-sizes))
(println "COUNTS" (count held-ints) (count held-pair) (count held-lit) (count held-vector) (count held-pair4) (count held-list))
