;; c_watch — a watched atom (the watch keeps nothing): old/new handed to the watch, retire before notify
(ns c-watch (:require [soak-lib :as s]))
(def K 200) (def W 50)
(def seen (atom 0))
(def a (atom (zipmap (range K) (range K))))
(add-watch a :w (fn [_ _ o n] (swap! seen inc)))
(defn round [r] (dotimes [i W] (swap! a assoc (mod (+ (* r W) i) K) [r i])))
(s/soak "c_watch" 200 20 round)
(println "seen" @seen)
