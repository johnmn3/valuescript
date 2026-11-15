;; a_kind_seq — an atom whose map holds a lazy seq and a list per entry
(ns a-kind-seq (:require [soak-lib :as s]))
(def K 200) (def W 50)
(def a (atom (zipmap (range K) (repeat '(1 2)))))
(defn round [r]
  (dotimes [i W]
    (swap! a assoc (mod (+ (* r W) i) K)
           (if (even? i) (map inc (range 5)) (list r i)))))
(s/soak "a_kind_seq" 200 20 round)
(println "count" (count @a))
