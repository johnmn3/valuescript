(ns m4-worker-id
  "M4: thread-worker? must be true on worker instances, false on main.
   Today the stub always returns false (transform.py rewires only
   thread-future, thread-join and thread-worker-loop)."
  (:require [vs.thread :refer [thread-future thread-join thread-worker?]]))
(let [f (thread-future (fn [] (thread-worker?)))]
  (println "worker-sees=" (thread-join f))
  (println "main-sees=" (thread-worker?)))
