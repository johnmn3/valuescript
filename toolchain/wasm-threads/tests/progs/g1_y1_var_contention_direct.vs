(ns g1-y1-var-contention-direct
  "G1 Y1 (a), THE TRAIN's gate for Y1 (D1-18): g1_y1_var_contention.vs with the two tasks spawned and joined DIRECTLY —
   f0 / f1 let-bound, each joined by name (g1_y2a_read_direct.vs's shape) — instead of through `mapv (fn [i]
   (thread-future …))` and `mapv thread-join`, the shape that trips `ClassCastException #object[]` with no atom at all
   (g1_y2a_cce_min.vs; Y2b). The property is unchanged: W workers each run 2,000 (alter-var-root #'counter inc); the root
   must end at W x 2,000. The work, the replay-safety (defonce; the joins checked before the print) and the printed line are
   the mapv version's. The mapv version is kept, and stays red under Y2b until its producer is fixed."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defonce counter 0)
(defonce a (atom 0))
(let [w 2
      f0 (thread-future (fn [] (dotimes [k 2000] (alter-var-root #'counter inc) (swap! a inc)) :done))
      f1 (thread-future (fn [] (dotimes [k 2000] (alter-var-root #'counter inc) (swap! a inc)) :done))
      j0 (thread-join f0)
      j1 (thread-join f1)]
  (when (= [j0 j1] [:done :done])
    (println "var-final=" counter "atom-final=" @a "expected=" (* w 2000))))
