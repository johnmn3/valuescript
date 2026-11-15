;; a_kind_record — an atom whose map holds defrecord instances: does the settle scan read a record (else HARD → the
;; deferred job is dropped and every write's path copy leaks)
(ns a-kind-record (:require [soak-lib :as s]))
(defrecord P [x y])
(def K 200) (def W 50)
(def a (atom (zipmap (range K) (map (fn [i] (->P i i)) (range K)))))
(defn round [r] (dotimes [i W] (swap! a assoc (mod (+ (* r W) i) K) (->P r i))))
(s/soak "a_kind_record" 200 20 round)
(println "x" (:x (get @a 3)))
