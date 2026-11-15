;; d_str_build — string building: str of many parts, apply str, string/join, subs, a class-15 big string per call
(ns d-str-build (:require [soak-lib :as s] [clojure.string :as cs]))
(def W 20)
(defn round [r]
  (dotimes [i W]
    (let [a (apply str (map (fn [j] (str "x" j)) (range 100)))
          b (cs/join "," (range 100))
          c (subs a 10 50)
          big (apply str (repeat 300 "abcdefghij"))]
      (+ (count a) (count b) (count c) (count big)))))
(s/soak "d_str_build" 200 20 round)
