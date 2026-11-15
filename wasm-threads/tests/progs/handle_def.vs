(ns handle-def
  "L05 C6 (T5): a future handle is a value: def-held, derefable, never nil at slot 0. The first thing a program
   spawns takes the first slot; a raw i32 slot index 0 read as nil in a value position, and `(def f ...)` then `@f`
   faulted in vs_thread_join (c7: \"joined= nil\"). `@f` comes FIRST, as the plan's test says: the blocking deref
   path (core.vs prog-h-vfuture-deref-slot), not a cell an earlier join already filled. Expected: `deref= 42`,
   `joined= 42`, and the verb gate line
   `vs mesh handle_def.vs --workers 2` exits 0 printing 42 on either host."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def f (thread-future (fn [] 42)))
(println "deref=" @f)
(println "joined=" (thread-join f))
