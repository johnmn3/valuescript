(ns java.util.concurrent.ForkJoinPool
  "java.util.concurrent.ForkJoinPool — the pool clojure.core.reducers' fold invokes its root task on (K6). invoke runs
   the task where it is called (java.util.concurrent.ForkJoinTask: a task runs once, where it is joined)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.concurrent.ForkJoinTask]))

(i/register-class! "java.util.concurrent.ForkJoinPool"
  {:super "java.lang.Object" :interfaces ["java.util.concurrent.ExecutorService"]
   :ctor (fn ([] (i/new-object "java.util.concurrent.ForkJoinPool" {})) ([n] (i/new-object "java.util.concurrent.ForkJoinPool" {})))
   :methods {"invoke"   (fn [this task] (i/invoke task "invoke"))
             "shutdown" (fn [this] nil)
             "getParallelism" (fn [this] 1)}})

(defn commonPool [] (i/new-object "java.util.concurrent.ForkJoinPool" {}))
