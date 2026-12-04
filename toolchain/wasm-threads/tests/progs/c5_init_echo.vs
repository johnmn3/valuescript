(ns c5-init-echo
  "C5: worker init replays all of _start. A top-level side effect must run
   exactly once per program run; today it runs 1+N times (main + N workers)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(println "INIT-RAN")
(let [f (thread-future (fn [] 1))]
  (println "join=" (thread-join f)))
