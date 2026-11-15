(ns tap-relay
  "L05 C16 (T17): `tap>` values from workers reach main's taps (VSv1: cross-worker tap relay). Main add-taps a fn that
   collects into an atom; four workers each `tap>` their own id; main sees all four within 1 s. Expected: `taps=
   [1 2 3 4]`."
  (:require [vs.thread :refer [worker-id]]))
(def seen (atom []))
(add-tap (fn [v] (swap! seen conj v)))
(let [fs (mapv (fn [_] (future (tap> (worker-id)) :sent)) (range 4))]
  (run! deref fs))
(loop [n 0]
  (when (and (< (count @seen) 4) (< n 100))
    (Thread/sleep 10)
    (recur (inc n))))
(println "taps=" (vec (sort @seen)))
