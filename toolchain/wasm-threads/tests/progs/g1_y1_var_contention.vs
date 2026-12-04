(ns g1-y1-var-contention
  "G1 Y1 (a), the mesh leg of vs/test/vs/var_atom_swap_test.vs: W workers each run 2,000 (alter-var-root #'counter inc); the root must end at W x 2,000.
   Replay-safe (l07_atom_contention.vs): defonce, and the joins checked before the print (a replayed join answers a dummy)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defonce counter 0)
(defonce a (atom 0))
(let [w 2
      futs (mapv (fn [i] (thread-future (fn [] (dotimes [k 2000] (alter-var-root #'counter inc) (swap! a inc)) :done))) (range w))
      rs (mapv thread-join futs)]
  (when (= rs [:done :done])
    (println "var-final=" counter "atom-final=" @a "expected=" (* w 2000))))
