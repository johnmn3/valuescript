(ns first-future
  "L13 C17 (mesh): the first future a program spawns takes gslot 0 -- a raw i32 0 that reads as nil if it reaches a
   value position unboxed -- and `future-done?` must change from false to true across a sleep. Expected:
   first= [false 7 true]."
  (:require [vs.thread]))
(let [f (future (Thread/sleep 150) 7)
      before (future-done? f)]
  (Thread/sleep 400)
  (println "first=" (pr-str [before @f (future-done? f)])))
