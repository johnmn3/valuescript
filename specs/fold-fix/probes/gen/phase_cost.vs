;; phase_cost.vs <file> — where the general fold path's time goes, phase by phase, on one file: the slurp, the cut
;; into 20,000-line chunks (vs.core/prog-h-fold-line-chunks: what F6 arm A' calls), then one chunk walked three ways —
;; counted, its lines' lengths summed, each line split at its `;`. ms a phase, on the caller's thread.
(ns phase-cost
  (:require [clojure.string :as str]))
(defn ms [a b] (quot (- b a) 1000000))
(let [path (first *command-line-args*)
      t0 (System/nanoTime)
      text (slurp path)
      n-bytes (count text)
      t1 (System/nanoTime)
      cs (vs.core/prog-h-fold-line-chunks text 20000)
      n-chunks (count cs)
      t2 (System/nanoTime)
      c0 (first cs)
      k (reduce (fn [a l] (+ a 1)) 0 c0)
      t3 (System/nanoTime)
      k2 (reduce (fn [a l] (+ a (count l))) 0 c0)
      t4 (System/nanoTime)
      k3 (reduce (fn [a l] (+ a (count (str/split l #";")))) 0 c0)
      t5 (System/nanoTime)]
  (println "PHASE bytes" n-bytes "slurp-ms" (ms t0 t1) "cut-ms" (ms t1 t2) "chunks" n-chunks
           "walk-ms" (ms t2 t3) "lines" k "lengths-ms" (ms t3 t4) "chars" k2 "split-ms" (ms t4 t5) "fields" k3))
