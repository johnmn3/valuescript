(ns m5-future-deref
  "M5: the `future` macro + `@` deref integration. deref of a future must
   block until the worker completes and yield the value (here ~200ms, :done).
   Today the handle is a raw i32 slot index and @ has no blocking integration
   with the TCB mailbox protocol."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def f (future (do (Thread/sleep 200) :done)))
(let [t0 (System/currentTimeMillis)
      v @f
      dt (- (System/currentTimeMillis) t0)]
  (println "v=" v "dt-ms=" dt))
