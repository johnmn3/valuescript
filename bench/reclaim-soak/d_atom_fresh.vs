;; d_atom_fresh — a fresh atom per call, swapped a few times, then dropped (a request-local atom)
(ns d-atom-fresh (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (let [a (atom {:n 0})]
      (dotimes [j 5] (swap! a update :n inc))
      (:n @a))))
(s/soak "d_atom_fresh" 200 20 round)
