(ns g1-y3-multi-contention
  "G1 Y3, the mesh leg of vs/test/vs/multimethod_atom_test.vs (f): W workers each defmethod K distinct dispatch values on
   one multimethod, then derive K distinct child tags under one parent in the global hierarchy; the end state must hold
   all W x K methods and all W x K derivations. Replay-safe (l07_atom_contention.vs, g1_y1_var_contention.vs): defmulti
   is defonce, and the joins are checked before the print (a replayed join answers a dummy)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defmulti mm identity)
(let [w 2
      k 300
      futs (mapv (fn [i]
                   (thread-future
                     (fn []
                       (dotimes [j k] (defmethod mm [i j] [_] j))
                       (dotimes [j k] (derive (keyword "g1y3" (str "c" i "-" j)) :g1y3/root))
                       :done)))
                 (range w))
      rs (mapv thread-join futs)]
  (when (= rs [:done :done])
    (println "methods=" (count (methods mm)) "derivs=" (count (descendants :g1y3/root)) "expected=" (* w k))))
