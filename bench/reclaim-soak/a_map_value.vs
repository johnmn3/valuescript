;; a_map_value — a_map_assoc with the swap!'s value taken (the value position: the version is marked as handed out)
(ns a-map-value (:require [soak-lib :as s]))
(def N 1000)
(def W 20)
(def a (atom (zipmap (range N) (range N))))
(defn round [r]
  (dotimes [i W]
    (let [x (swap! a assoc (mod (+ (* r W) i) N) (+ 5000 r))]
      (count x))))
(s/soak "a_map_value" 100 10 round)
(println "count" (count @a))
