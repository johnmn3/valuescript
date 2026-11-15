(ns close-wakes-taker
  "L13 C11/C12 (mesh; carries m4's `close!` wakes a parked reader): a worker parks in `<!!`; `close!` wakes it with
   nil, and a later `>!!` throws. VSv1: runtime.js :6120-6136. Expected: close= [nil true :closed]."
  (:require [vs.thread :refer [worker-id]]))
(when (zero? (worker-id))
  (let [s (stream)
        r (future (<!! s))]
    (Thread/sleep 200)
    (close! s)
    (println "close=" (pr-str [@r (closed? s)
                               (try (>!! s 1) :no-throw (catch IllegalStateException e :closed))]))))
