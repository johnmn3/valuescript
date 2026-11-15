;; c_agent_send — suspect A1 (`defect-leak-hunt` census): prog-h-agent-run writes, marks and notifies, and never
;; retires the version it replaced. A long-lived agent of a K-entry map, W sends a round, each replacing one entry.
(ns c-agent-send (:require [soak-lib :as s]))
(def K 200)
(def W 50)
(def a (agent (zipmap (range K) (range K))))
(defn round [r]
  (dotimes [i W]
    (send a assoc (mod (+ (* r W) i) K) [r i])))
(s/soak "c_agent_send" 200 20 round)
(println "agent-count" (count @a))
