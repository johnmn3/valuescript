(ns pscr-cost (:require [clojure.string :as str]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(def text (wasi/path-read file))
(def lines (str/split-lines text))
(def names (vec (map (fn [l] (subs l 0 (str/index-of l ";"))) (take 20000 lines))))
(def nn (count names))
;; A: the fused nine-operand row, 250,000 calls
(defn run-a []
  (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)]
    (try
      (loop [i 0]
        (if (< i 250000)
          (let [t (- (mod i 999) 500)
                o (vs.ThreadUnsafePscr/add-row! tab (nth names (mod i nn)) t t t 1 0 0 0)]
            (recur (inc i)))
          (vs.ThreadUnsafePscr/to-persistent! tab)))
      (finally (vs.ThreadUnsafePscr/close! tab)))))
(def ta (System/nanoTime))
(def ra (run-a))
(println "PSCR A add-row! (9 operands) x 250000: ms" (ms ta) "stations" (count ra))
;; B: the row as nf stage! calls and one add!
(defn run-b []
  (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)]
    (try
      (loop [i 0]
        (if (< i 250000)
          (let [t (- (mod i 999) 500)]
            (vs.ThreadUnsafePscr/stage! tab 0 t)
            (vs.ThreadUnsafePscr/stage! tab 1 t)
            (vs.ThreadUnsafePscr/stage! tab 2 t)
            (vs.ThreadUnsafePscr/stage! tab 3 1)
            (vs.ThreadUnsafePscr/add! tab (nth names (mod i nn)))
            (recur (inc i)))
          (vs.ThreadUnsafePscr/to-persistent! tab)))
      (finally (vs.ThreadUnsafePscr/close! tab)))))
(def tb (System/nanoTime))
(def rb (run-b))
(println "PSCR B stage! x4 + add! x 250000: ms" (ms tb) "stations" (count rb) "equal" (= ra rb))
;; C: the loop alone (the name read, the arithmetic)
(defn run-c []
  (loop [i 0 acc 0]
    (if (< i 250000)
      (let [t (- (mod i 999) 500)]
        (recur (inc i) (+ acc (count (nth names (mod i nn))) t)))
      acc)))
(def tc (System/nanoTime))
(def rc (run-c))
(println "PSCR C the loop alone x 250000: ms" (ms tc) rc)
