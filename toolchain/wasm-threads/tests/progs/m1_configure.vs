(ns m1-configure
  "M1 probe: thread-configure-pool does not exist in vs.thread. This program
   must fail to compile with an unresolved-symbol error until the API lands."
  (:require [vs.thread :as th]))
(println (th/thread-configure-pool {:threads 4}))
