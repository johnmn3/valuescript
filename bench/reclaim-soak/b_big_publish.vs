;; b_big_publish — valve V1 (`defect-leak-hunt` census): a unit whose scan cannot conclude inside RT_SCAN_BUDGET
;; (32,768 visits) queues NOTHING, so every temporary of that unit leaks with it. A round publishes a fresh N-element
;; vector into an atom (reset!: the unit's roots reach N births) beside control's garbage; at small N the garbage is
;; reclaimed, past the line the whole unit's garbage stays. Run at N = 1,000 … 50,000 (-D N=…).
(ns b-big-publish (:require [soak-lib :as s]))
(def N 1000)
(def a (atom []))
(defn round [r]
  (reset! a (vec (range r (+ r N))))
  (dotimes [i 50]
    (let [v (vec (map inc (range 20)))
          m (zipmap (range 10) v)]
      (count (str "r" r "-" i (get m 3))))))
(s/soak "b_big_publish" 60 6 round)
(println "count" (count @a))
