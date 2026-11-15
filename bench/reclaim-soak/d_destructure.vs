;; d_destructure — map/vector destructuring, varargs, apply, into, merge, select-keys, update — everyday code
(ns d-destructure (:require [soak-lib :as s]))
(def W 50)
(defn f [{:keys [a b] :or {b 2}} & more] (+ a b (count more)))
(defn round [r]
  (dotimes [i W]
    (let [m (merge {:a i} {:b r} {:c 3})
          [x y & zs] (vec (range 6))]
      (+ (apply f m (range 3)) x y (count zs) (count (select-keys m [:a :c])) (count (into [] (keys m)))))))
(s/soak "d_destructure" 200 20 round)
