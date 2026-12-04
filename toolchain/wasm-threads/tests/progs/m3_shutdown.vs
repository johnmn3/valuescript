(ns m3-shutdown
  "M3 probe: thread-shutdown does not exist in vs.thread. This program must
   fail to compile with an unresolved-symbol error until the API lands."
  (:require [vs.thread :as th]))
(let [f (th/thread-future (fn [] 1))]
  (println "joined=" (th/thread-join f)))
(println (th/thread-shutdown))
