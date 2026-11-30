;; PAR firing matrix — which site shapes does PAR lower on this pair?
;; A: defn step over a vector seed. B: defn step over a line-view seed.
;; C: core step over a vector seed.  D: core step over a line-view seed.
;; The par-place stats [spawned serial] are printed after each site: a delta
;; in the PAR build only means PAR fired; a delta in both builds means a
;; VS_PAR-independent path fired; no delta means sequential.
;;   matrix <file-with-lines>
(ns matrix
  (:require [clojure.string :as str]))

(def file (first (filter #(not= "--" %) *command-line-args*)))

(defn dbl [x] (+ x x))

(defn line-sum [line]
  (reduce + 0 (map int line)))

(def v (vec (range 1 50001)))
(def lines (str/split-lines (slurp file)))

(defn stats [] (deref (vs.core/prog-h-par-place)))

(println "s0" (stats))
(def a (reduce + 0 (map dbl v)))
(println "A defn/vector" a (stats))
(def c (reduce + 0 (map inc v)))
(println "C core/vector" c (stats))
(def b (reduce + 0 (map line-sum lines)))
(println "B defn/lineview" b (stats))
(def d (reduce + 0 (map count lines)))
(println "D core/lineview" d (stats))
