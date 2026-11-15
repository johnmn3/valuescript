;; a_map_deref — a_map_assoc with a deref between writes (the read that marks): every write's old version is the
;; escape mark's — the shape of a server that reads its state, then writes it
(ns a-map-deref (:require [soak-lib :as s]))
(def N 1000)
(def W 20)
(def a (atom (zipmap (range N) (range N))))
(defn round [r]
  (dotimes [i W]
    (let [m @a]
      (swap! a assoc (mod (+ (* r W) i) N) (+ (count m) r)))))
(s/soak "a_map_deref" 100 10 round)
(println "count" (count @a))
