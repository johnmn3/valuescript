(ns flatuse.flat-alone
  "eve.flat ALONE (what a user's one require gives): does the public surface reach its lane on ValueScript?
   A measurement probe (lane M eve-pin), not product code."
  (:require [eve.flat :as flat]))

(println "USE flat/pack with only eve.flat required:")
(println (try (let [p (flat/pack [{:id 1}])] (str "packed: " (type p)))
              (catch Throwable e (str "threw: " (ex-message e) " " (pr-str (ex-data e))))))
