(ns mergep
  (:require [clojure.string :as str] [vs.memstat :as ms]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))

(def lines (vec (take 50000 (str/split-lines (slurp file)))))
(def names (vec (distinct (map (fn [l] (subs l 0 (str/index-of l ";"))) lines))))
(def n (count names))
(def m0 (persistent! (reduce (fn [a nm] (assoc! a nm [1 2 3 4])) (transient {}) names)))
(def v4 [5 6 7 8])

(defn lap [label k t0]
  (let [l (ms/lap!) ab (ms/lap-bytes l) a (nth ab 0) us (quot (- (System/nanoTime) t0) 1000)]
    (println label "n" k "B/op" (quot a k) "ns/op" (quot (* 1000 us) k) "allocs" (subvec l 0 16))))

(ms/lap!)
(dotimes [r 2]
  (let [t (System/nanoTime) x (reduce (fn [m nm] (assoc m nm v4)) m0 names)] (lap "assoc-persistent-vecval" n t))
  (let [t (System/nanoTime) x (reduce (fn [m nm] (assoc m nm 7)) m0 names)] (lap "assoc-persistent-scalar" n t))
  (let [t (System/nanoTime) x (persistent! (reduce (fn [m nm] (assoc! m nm v4)) (transient m0) names))] (lap "assoc!-transient-vecval" n t))
  (let [t (System/nanoTime) x (reduce (fn [a nm] (if (get m0 nm) (inc a) a)) 0 names)] (lap "get-persistent" n t))
  (let [t (System/nanoTime) x (reduce-kv (fn [a k v] (inc a)) 0 m0)] (lap "reduce-kv-empty" n t))
  (let [t (System/nanoTime) x (reduce-kv (fn [m k v] (assoc m k v)) m0 m0)] (lap "reduce-kv-assoc-same" n t)))
