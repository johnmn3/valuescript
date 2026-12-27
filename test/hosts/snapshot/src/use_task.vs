(ns use-task (:require [snap.task :as p]))
(println :task p/answer @(future (inc p/answer)))
