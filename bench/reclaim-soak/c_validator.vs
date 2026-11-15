;; c_validator — an atom guarded by a validator the protocol does NOT know (a closure): every candidate is handed out
(ns c-validator (:require [soak-lib :as s]))
(def K 200) (def W 50)
(def a (atom (zipmap (range K) (range K)) :validator (fn [m] (map? m))))
(defn round [r] (dotimes [i W] (swap! a assoc (mod (+ (* r W) i) K) [r i])))
(s/soak "c_validator" 200 20 round)
(println "count" (count @a))
