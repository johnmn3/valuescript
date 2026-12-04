(ns g1-y7-var-meta-contention-direct
  "G1 Y7 (Act 1 D1-2 item 2, the Var block: meta / flags / mark), the mesh leg of vs/test/vs/var_block_atom_test.vs: two
   tasks spawned and joined DIRECTLY — f0 / f1 let-bound, each joined by name (g1_y1_var_contention_direct.vs's shape) —
   each run 2,000 (alter-meta! #'counter update :n (fnil inc 0)) beside a (swap! a inc) control. alter-meta! of a var is a
   swap of the var's meta atom with f run INSIDE it, so the meta's :n must end at W x 2,000, as the atom does. Replay-safe
   as Y1's: the mesh replays a program's top-level forms at worker init, and a `defonce` with no metadata of its own ends
   in prog-h-def-var! (analyzer.vs: no def-var-meta-form), which never writes the var's meta; the joins are checked
   before the print."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defonce counter 0)
(defonce a (atom 0))
(let [w 2
      f0 (thread-future (fn [] (dotimes [k 2000] (alter-meta! #'counter update :n (fnil inc 0)) (swap! a inc)) :done))
      f1 (thread-future (fn [] (dotimes [k 2000] (alter-meta! #'counter update :n (fnil inc 0)) (swap! a inc)) :done))
      j0 (thread-join f0)
      j1 (thread-join f1)]
  (when (= [j0 j1] [:done :done])
    (println "meta-final=" (:n (meta #'counter)) "atom-final=" @a "expected=" (* w 2000))))
