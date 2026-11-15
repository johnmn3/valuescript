;; c_reset_vals — reset-vals! of a path copy the program built from a deref
(ns c-reset-vals (:require [soak-lib :as s]))
(def K 200) (def W 50)
(def a (atom (zipmap (range K) (range K))))
(defn round [r] (dotimes [i W] (let [[o n] (reset-vals! a (assoc @a (mod (+ (* r W) i) K) [r i]))] (count n))))
(s/soak "c_reset_vals" 200 20 round)
(println "count" (count @a))
