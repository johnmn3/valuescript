;; d_exception — ex-info thrown and caught per call, its data map and message read
(ns d-exception (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (try (throw (ex-info (str "boom " i) {:r r :i i}))
         (catch Exception e (count (str (ex-message e) (:i (ex-data e))))))))
(s/soak "d_exception" 200 20 round)
