(ns mini.core)
(defn g [a] (let [x (+ a 1)] (let [y (+ x 1)] (let [z (+ y 1)] z))))
