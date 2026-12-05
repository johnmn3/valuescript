(ns threads-core
  "The browser mesh's done bar (chat-peer IMPL-PLAN §U4), one line each, read by test/hosts/browser/threads_test.py: the
   main thread's id, a future's thread id (a worker's: >= 1, not main's), a future's value, a cljs-thread spawn's
   yielded value, and the pool size the program sees (the mesh program's count)."
  (:require [vs.thread :as thread]
            [cljs-thread.core :refer [spawn]]))

(println "main-worker-id" (thread/worker-id))
(println "future-worker-id" @(future (thread/worker-id)))
(println "future-sum" @(future (+ 1 2)))
(println "spawn-yield" @(spawn (yield 42)))
(println "pool-size" (thread/available-processors))
