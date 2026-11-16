(ns walkprobe
  (:require [walkx :as walk]))
;; the block walk over a fixed-layout instance, run on a copy of vs.net.walk without its one blob-io user (upload!),
;; which loads eve's codec and walls on this box. A probe, not product code.
(deftype WkP [^:int32 x ^:int32 y])
(deftype WkQ [a b])
(defn show [label v] (println "WALK" label "=>" (pr-str v)))
(defn try-walk [label v]
  (try (let [w (walk/walk-all v (fn [_] false))]
         (show label {:blocks (count (:blocks w)) :keys (count (:keys w)) :kinds (frequencies (vals (:kinds w)))}))
       (catch :default e (show label (str "THROWS " (ex-message e))))))
(defn try-key [label v]
  (try (show label (walk/value-key v)) (catch :default e (show label (str "THROWS " (ex-message e))))))
(try-walk "control [1 \"station-string\" [2 3]]" [1 "station-string" [2 3]])
(try-walk "control [\"station-string\"]" ["station-string"])
(try-walk "[(WkP. 1 2) \"station-string\"]" [(WkP. 1 2) "station-string"])
(try-walk "[(WkP. 1 2)]" [(WkP. 1 2)])
(try-walk "{:k (WkQ. \"name-in-a-field\" [1 2 3])}" {:k (WkQ. "name-in-a-field" [1 2 3])})
(try-walk "control {:k [\"name-in-a-field\" [1 2 3]]}" {:k ["name-in-a-field" [1 2 3]]})
(try-walk "the instance itself (WkP. 1 2)" (WkP. 1 2))
(try-key "value-key of the instance itself" (WkP. 1 2))
(show "one root key for [(WkP. 1 2)] and [(WkP. 1 3)]" (= (walk/value-key [(WkP. 1 2)]) (walk/value-key [(WkP. 1 3)])))
(println "WALK done")
