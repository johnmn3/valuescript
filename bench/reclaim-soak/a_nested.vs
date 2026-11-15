;; a_nested — the server-state shape: {:users {id {:name … :hits n}}} with N users, W update-in swaps a round
(ns a-nested (:require [soak-lib :as s]))
(def N 300)
(def W 20)
(def a (atom {:users (into {} (map (fn [i] [i {:name (str "user" i) :hits 0 :tags [:a :b]}]) (range N)))}))
(defn round [r]
  (dotimes [i W]
    (swap! a update-in [:users (mod (+ (* r W) i) N) :hits] inc)))
(s/soak "a_nested" 100 10 round)
(println "hits" (reduce + (map :hits (vals (:users @a)))))
