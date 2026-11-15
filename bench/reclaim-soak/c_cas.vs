;; c_cas — compare-and-set! of a path copy of a deref
(ns c-cas (:require [soak-lib :as s]))
(def K 200) (def W 50)
(def a (atom (zipmap (range K) (range K))))
(defn round [r] (dotimes [i W] (let [o @a] (compare-and-set! a o (assoc o (mod (+ (* r W) i) K) [r i])))))
(s/soak "c_cas" 200 20 round)
(println "count" (count @a))
