(ns mini.core)
(defn f [a] (+ a 1))
(defn g [a] (let [x (f a)] x))
