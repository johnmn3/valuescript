(ns g1-y3-multi-contention-direct
  "G1 Y3, THE TRAIN's gate for Y3 (D1-18): g1_y3_multi_contention.vs with the two tasks spawned and joined DIRECTLY —
   f0 / f1 let-bound, each joined by name (g1_y2a_read_direct.vs's shape) — instead of through `mapv (fn [i]
   (thread-future …))` and `mapv thread-join`, the shape that trips `ClassCastException #object[]` with no atom at all
   (g1_y2a_cce_min.vs; Y2b). The property is unchanged: W workers each defmethod K distinct dispatch values on one
   multimethod, then derive K distinct child tags under one parent; the end state must hold all W x K methods and all
   W x K derivations. The work is the mapv version's task body as a defn (each task calls it with its own i), the
   replay-safety (defmulti is defonce; the joins checked before the print) and the printed line are unchanged. The mapv
   version is kept, and stays red under Y2b until its producer is fixed."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defmulti mm identity)
(defn run-worker [i k]
  (dotimes [j k] (defmethod mm [i j] [_] j))
  (dotimes [j k] (derive (keyword "g1y3" (str "c" i "-" j)) :g1y3/root))
  :done)
(let [w 2
      k 300
      f0 (thread-future (fn [] (run-worker 0 k)))
      f1 (thread-future (fn [] (run-worker 1 k)))
      j0 (thread-join f0)
      j1 (thread-join f1)]
  (when (= [j0 j1] [:done :done])
    (println "methods=" (count (methods mm)) "derivs=" (count (descendants :g1y3/root)) "expected=" (* w k))))
