(ns p1-noop
  "P1/P2: minimal threaded program. Spawns and joins ONE trivial future (so
   transform.py finds its invoke dispatcher -- a program that never calls
   thread-future has no dispatcher to rewire); _start is otherwise ~empty,
   so measured startup cost is spawn+init, not work."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [f (thread-future (fn [] 1))]
  (println "noop-done" (thread-join f)))
