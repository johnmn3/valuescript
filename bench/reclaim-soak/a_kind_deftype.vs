;; a_kind_deftype — an atom whose map holds deftype instances
(ns a-kind-deftype (:require [soak-lib :as s]))
(deftype T [x y])
(def K 200) (def W 50)
(def a (atom (zipmap (range K) (map (fn [i] (T. i i)) (range K)))))
(defn round [r] (dotimes [i W] (swap! a assoc (mod (+ (* r W) i) K) (T. r i))))
(s/soak "a_kind_deftype" 200 20 round)
(println "x" (.-x (get @a 3)))
