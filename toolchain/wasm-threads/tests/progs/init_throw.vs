(ns init-throw
  "L05 C3 (T3): a throw in a top-level form fails the run loudly, where it threw, and never hangs. The reader's
   t3_init_throw.vs: before this work, worker init replayed _start, the replayed throw escaped vs_worker_init, and the
   host's init barrier waited forever (rc 124). With no replay the throw is MAIN's: `RUN-TRIP form 3 throw ...` on
   stderr and a non-zero exit within seconds, the error named. `after` must never print."
  (:require [vs.thread :refer [thread-future thread-join]]))
(println "before")
(throw (ex-info "init-boom" {:why :t3}))
(println "after")
(println "join=" (thread-join (thread-future (fn [] 1))))
