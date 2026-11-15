;; d_sorted — sorted maps/sets, sort / sort-by, frequencies, group-by per call
(ns d-sorted (:require [soak-lib :as s]))
(def W 20)
(defn round [r]
  (dotimes [i W]
    (let [sm (into (sorted-map) (map (fn [j] [(mod (* j 7) 50) j]) (range 50)))
          ss (into (sorted-set) (range 30))
          srt (sort-by - (range 50))
          fr (frequencies (map #(mod % 5) (range 50)))
          gb (group-by even? (range 50))]
      (+ (count sm) (count ss) (first srt) (count fr) (count gb)))))
(s/soak "d_sorted" 200 20 round)
