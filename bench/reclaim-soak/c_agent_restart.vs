;; c_agent_restart — suspect A2: an agent failed by a throwing action, restarted with a new K-entry state each round
(ns c-agent-restart (:require [soak-lib :as s]))
(def K 200) (def W 10)
(def a (agent (zipmap (range K) (range K))))
(defn round [r]
  (dotimes [i W]
    (send a (fn [_] (throw (ex-info "boom" {}))))
    (restart-agent a (assoc (zipmap (range K) (range K)) 0 [r i]))))
(s/soak "c_agent_restart" 200 20 round)
(println "count" (count @a))
