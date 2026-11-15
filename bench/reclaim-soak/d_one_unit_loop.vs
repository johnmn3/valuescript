;; d_one_unit_loop — control's workload with NO unit boundary: every round inside the one top-level form, read without
;; a unit (soak-nounit). Unit-end reclaim (S7) runs at a unit's end, so a long loop in one form keeps every temporary
;; until the form ends — the shape of a CLI program's main loop that neither returns nor runs tasks.
(ns d-one-unit-loop (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (let [v (vec (map inc (range 20)))
          m (zipmap (range 10) v)
          t (str "r" r "-" i)]
      (count (str t (get m 3))))))
(s/soak-nounit "d_one_unit_loop" 100 10 round)
