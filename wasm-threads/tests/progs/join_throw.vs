(ns join-throw
  "L05 C5 (T4): a thrown worker task rethrows its payload at the joiner; neither a throw nor a cancel hangs. Before
   this work the worker's task state 4 (thrown) was never joinable and the joiner blocked forever (the reader's
   t4_err.vs: rc 124 at 140 s). Expected: `join= boom` in well under 2 s at one worker."
  (:require [vs.thread :refer [thread-future thread-join]]))
(println "join="
         (try (thread-join (thread-future (fn [] (throw (ex-info "boom" {})))))
              (catch Exception e (ex-message e))))
