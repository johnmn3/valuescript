(ns init-once
  "L05 C3 (T2): a top-level side effect runs exactly once per program run, however many workers there are. The
   program prints INIT-RAN at top level, counts it in an atom, and has six futures read the atom. Worker init replays
   nothing (transform.py WORKER INIT: a worker adopts the globals image main publishes), so with `--workers 3`
   INIT-RAN prints once and the atom is 1. Today (the replay): INIT-RAN prints 1+N times (c5: \"INIT-RAN printed 4x
   with --workers 3\"). Expected: one INIT-RAN, then `sum= 21 counter= 1` (the six futures return i + the counter:
   0+1+...+5 = 15, plus 6 x 1)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(println "INIT-RAN")
(def counter (atom 0))
(swap! counter inc)
(let [fs (mapv (fn [i] (thread-future (fn [] (+ i @counter)))) (range 6))]
  (println "sum=" (reduce + (mapv thread-join fs)) "counter=" @counter))
