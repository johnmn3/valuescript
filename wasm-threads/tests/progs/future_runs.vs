(ns future-runs
  "L13 C1 (mesh): a future's body starts without any deref. The body runs on a worker; main never derefs, sleeps, and
   reads the effect. Expected: runs= 1 (Clojure: `future` submits at creation). VSv1: runtime.js
   `_dispatchIntoVFuture` :160-188."
  (:require [vs.thread]))
(let [a (atom 0)
      f (future (swap! a inc))]
  (Thread/sleep 100)
  (println "runs=" @a))
