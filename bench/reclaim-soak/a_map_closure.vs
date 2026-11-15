;; a_map_closure — a_map_assoc through a swap fn the protocol does NOT know (a closure): old is marked before the fn
;; sees it, the winner marked, the replaced version retired under the winner's mark (swap-loop!).
(ns a-map-closure (:require [soak-lib :as s]))
(def N 1000)
(def W 20)
(def a (atom (zipmap (range N) (range N))))
(defn round [r]
  (dotimes [i W]
    (let [k (mod (+ (* r W) i) N)]
      (swap! a (fn [m] (assoc m k (+ 5000 r)))))))
(s/soak "a_map_closure" 100 10 round)
(println "count" (count @a))
