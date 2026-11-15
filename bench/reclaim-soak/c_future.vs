;; c_future — a future, a promise and a delay made and dereffed per call (their cells: rt-atom-write! with no retire)
(ns c-future (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (let [f (future (+ r i))
          p (promise)
          d (delay (* r i))]
      (deliver p [r i])
      (+ @f (count @p) @d))))
(s/soak "c_future" 200 20 round)
