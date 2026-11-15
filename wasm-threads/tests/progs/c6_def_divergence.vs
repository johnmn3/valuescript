(ns c6-def-divergence
  "C6: top-level (def answer (thread-join (thread-future ...))). During the
   worker _start replay init_active=1 so spawn returns dummy slot 0 and join
   returns 0 immediately; the replayed def silently binds the dummy. Every
   instance's `answer` must agree with main's (42)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def answer (thread-join (thread-future (fn [] 42))))
(println "main-answer=" answer)
(let [f1 (thread-future (fn [] answer))
      f2 (thread-future (fn [] answer))]
  (println "worker-answer-1=" (thread-join f1))
  (println "worker-answer-2=" (thread-join f2)))
