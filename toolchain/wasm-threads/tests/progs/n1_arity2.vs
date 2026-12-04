(ns n1-arity2
  "N1: only the 1-arity leg of thread-future is rewired by transform.py
   (find_func returns the smallest func index). The 2-arity leg keeps its
   serial inline body: (thread-future f x) runs (f x) on the CALLING thread
   during spawn. A spawned future must return from spawn immediately; today
   the 2-arity spawn blocks ~300ms (the body runs inline on main)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [t0 (System/currentTimeMillis)
      f1 (thread-future (fn [] (Thread/sleep 300) :one))
      t1 (System/currentTimeMillis)
      f2 (thread-future (fn [x] (Thread/sleep 300) x) :two)
      t2 (System/currentTimeMillis)
      r1 (thread-join f1)]
  (println "spawn1-ms=" (- t1 t0))
  (println "spawn2-ms=" (- t2 t1))
  (println "r1=" r1))
