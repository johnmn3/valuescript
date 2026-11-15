;; a_vec_assoc — an atom holding an N-element vector, W assoc swaps a round (a vector's scan line differs from a map's)
(ns a-vec-assoc (:require [soak-lib :as s]))
(def N 1000)
(def W 20)
(def a (atom (vec (range N))))
(defn round [r]
  (dotimes [i W]
    (swap! a assoc (mod (+ (* r W) i) N) (+ 5000 r))))
(s/soak "a_vec_assoc" 100 10 round)
(println "count" (count @a))
