(ns m2-pcalls
  "M2 probe: thread-pcalls does not exist in vs.thread. This program must fail
   to compile with an unresolved-symbol error until the API lands."
  (:require [vs.thread :as th]))
(println (th/thread-pcalls (fn [] :a) (fn [] :b) (fn [] :c)))
