;; d_transient — a transient vector and map built and persisted per call, then dropped
(ns d-transient (:require [soak-lib :as s]))
(def W 20)
(defn round [r]
  (dotimes [i W]
    (let [v (persistent! (reduce conj! (transient []) (range 100)))
          m (persistent! (reduce (fn [t k] (assoc! t k i)) (transient {}) (range 50)))]
      (+ (count v) (count m)))))
(s/soak "d_transient" 200 20 round)
