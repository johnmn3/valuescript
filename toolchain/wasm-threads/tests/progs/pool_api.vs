(ns pool-api
  "L05 C11 (T12): pool control follows VSv1 (thread.js pool API). `(available-processors)` is the --workers count;
   `(thread-pcalls f g)` is [(f) (g)] with both run on workers (VSv1 thread.js:1322-1335); `(thread-shutdown)` answers
   nil (VSv1 runtime.js:6186-6189) and a spawn after it throws java.util.concurrent.RejectedExecutionException
   (ExecutorService's contract; the plan's C11). Run with --workers 2. Expected: procs= 2, pcalls= [1 2],
   workers= [1 2], shutdown= nil, after= :rejected."
  (:require [vs.thread :refer [worker-id thread-future thread-join thread-pcalls thread-shutdown available-processors]]))
(println "procs=" (available-processors))
(println "pcalls=" (vec (thread-pcalls (fn [] 1) (fn [] 2))))
(println "workers=" (vec (sort (thread-pcalls (fn [] (worker-id)) (fn [] (worker-id))))))
(println "shutdown=" (thread-shutdown))
(println "after=" (try (thread-join (thread-future (fn [] 1))) (catch java.util.concurrent.RejectedExecutionException e :rejected)))
