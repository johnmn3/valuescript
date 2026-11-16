(ns walkrows
  (:require [walkx :as walk]))
;; the walk test's own rows (net_walk_test.vs a-fixed-layout-instance-is-refused-by-name), evaluated one by one on a
;; copy of vs.net.walk without upload! — the test file itself walls on this box. A probe, not product code.
(deftype WkP [^:int32 x ^:int32 y])
(deftype WkQ [a b])
(defn refused? [f] (try (f) "no throw" (catch :default e (if (re-find #"fixed-layout deftype instance" (ex-message e)) "REFUSED BY NAME" (str "other throw: " (ex-message e))))))
(defn show [label v] (println "ROW" label "=>" (pr-str v)))
(show "root walk-all" (refused? (fn [] (walk/walk-all (WkP. 1 2) (fn [_] false)))))
(show "root value-key" (refused? (fn [] (walk/value-key (WkP. 1 2)))))
(show "{:k (WkQ. …)}" (refused? (fn [] (walk/walk-all {:k (WkQ. "name-in-a-field" [1 2 3])} (fn [_] false)))))
(show "{:p (WkP. 1 2) :s \"station\"}" (refused? (fn [] (walk/walk-all {:p (WkP. 1 2) :s "station"} (fn [_] false)))))
(show "keys apart for a field apart" (not= (walk/value-key {:k (WkP. 1 2)}) (walk/value-key {:k (WkP. 1 3)})))
(show "one key for equal fields" (= (walk/value-key {:k (WkP. 1 2)}) (walk/value-key {:k (WkP. 1 2)})))
(show "control blocks" (count (:blocks (walk/walk-all {:k ["name-in-a-field" [1 2 3]]} (fn [_] false)))))
(println "ROWS done")
