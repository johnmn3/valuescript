(ns poll-pending
  "L13 C9 (mesh): `poll-any` / `poll-all` never block and answer nil while members are pending; `wait-all` blocks
   for every member. Expected: poll= [nil nil [1 2]]."
  (:require [vs.thread]))
(let [f1 (future (Thread/sleep 300) 1)
      f2 (future (Thread/sleep 300) 2)
      ws (waitable-set [f1 f2])
      a (poll-any ws)
      b (poll-all ws)
      c (wait-all ws)]
  (println "poll=" (pr-str [a b c])))
