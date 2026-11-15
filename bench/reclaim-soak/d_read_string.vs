;; d_read_string — the reader per call: read-string of a small form
(ns d-read-string (:require [soak-lib :as s]))
(def W 20)
(defn round [r]
  (dotimes [i W]
    (let [f (read-string (str "{:a [1 2 " i "] :b \"x\" :c (+ 1 " r ")}"))]
      (count f))))
(s/soak "d_read_string" 200 20 round)
