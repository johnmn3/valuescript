;; d_closure — closures made, called and dropped (partial, comp, fn literals capturing locals)
(ns d-closure (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (let [f (partial + r)
          g (comp inc f)
          h (fn [x] (+ x i r))]
      (+ (f 1) (g 2) (h 3) (reduce + (map h (range 5)))))))
(s/soak "d_closure" 200 20 round)
