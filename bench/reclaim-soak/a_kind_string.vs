;; a_kind_string — an atom whose map holds strings built by str (short and class-15 long ones)
(ns a-kind-string (:require [soak-lib :as s]))
(def K 200) (def W 50)
(def a (atom (zipmap (range K) (map str (range K)))))
(defn round [r]
  (dotimes [i W]
    (swap! a assoc (mod (+ (* r W) i) K)
           (if (zero? (mod i 10)) (apply str (repeat 120 (str "r" r "i" i))) (str "r" r "i" i)))))
(s/soak "a_kind_string" 200 20 round)
(println "count" (count @a))
