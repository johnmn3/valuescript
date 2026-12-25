(ns snap.task)
(def answer @(future (reduce + (range 1000))))
