;; b_long_writes — the S9 bounds over a long run: W statement swaps a round on a small atom (each a publish: one roots
;; journal append, one hold) beside control's garbage, for R rounds — past RCAP (262,140 root appends) and the retired
;; list's 131,070 entries. Watch jr ovf (the roots ring: `defect-roots-journal-drain`'s subject), ovf (the retired
;; list) and reclaimed/round over time.
(ns b-long-writes (:require [soak-lib :as s]))
(def W 500)
(def R 700)
(def a (atom {:n 0}))
(defn round [r]
  (dotimes [i W] (swap! a update :n inc))
  (dotimes [i 20]
    (let [v (vec (map inc (range 20)))]
      (count (str "r" r "-" i (nth v 3))))))
(s/soak "b_long_writes" R 50 round)
(println "n" (:n @a))
