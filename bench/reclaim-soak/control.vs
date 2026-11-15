;; control — a round of pure temporaries (a lazy seq, a vector, a map, a string), nothing kept: every byte a round
;; makes is its unit's birth and no root reaches it. Expected FLAT.
(ns control (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (let [v (vec (map inc (range 20)))
          m (zipmap (range 10) v)
          t (str "r" r "-" i)]
      (count (str t (get m 3))))))
(s/soak "control" 200 20 round)
