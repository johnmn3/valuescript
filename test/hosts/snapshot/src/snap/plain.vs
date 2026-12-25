(ns snap.plain)
(def seen (atom 0))
(swap! seen inc)
(def table (reduce (fn [m i] (assoc m i (* i i))) {} (range 2000)))
