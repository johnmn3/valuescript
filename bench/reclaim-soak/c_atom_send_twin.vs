;; c_atom_send_twin — c_agent_send's shape through swap! (the protocol that retires): the agent shape's control
(ns c-atom-send-twin (:require [soak-lib :as s]))
(def K 200)
(def W 50)
(def a (atom (zipmap (range K) (range K))))
(defn round [r]
  (dotimes [i W]
    (swap! a assoc (mod (+ (* r W) i) K) [r i])))
(s/soak "c_atom_send_twin" 200 20 round)
(println "atom-count" (count @a))
