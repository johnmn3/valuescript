(ns c7-def-slot0
  "C7: DESIGN.md documents that future handles MUST be let-held, not def-held:
   `def` of slot 0 corrupts the handle (nil/false sentinel collision). This
   program def-holds the FIRST future (deterministic slot 0: future 0 -> worker
   0, slot 0) and joins it; the join must return the computed value 41."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def f (thread-future (fn [] 41)))
(println "joined=" (thread-join f))
