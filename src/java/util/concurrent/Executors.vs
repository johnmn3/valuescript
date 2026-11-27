(ns java.util.concurrent.Executors
  "java.util.concurrent.Executors — the factories (UP1 A6c; A6-CONTRACT.md §4). Every factory answers a
   java.util.concurrent.ThreadPoolExecutor whose tasks run on the run's workers (see that file: multi-threaded, no
   thread bindings inside a task); a thread count or a ThreadFactory argument is accepted — the workers are the run's
   (a worker a core), not the factory's count." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.concurrent.ThreadPoolExecutor :as tpe]
            [java.util.concurrent.FutureTask :as ft]))

(defn newFixedThreadPool
  "Executors/newFixedThreadPool (n [factory]); n < 1 is the JDK's IllegalArgumentException"
  ([n] (when (< n 1) (i/throw! "java.lang.IllegalArgumentException" nil)) (tpe/-new "fixed"))
  ([n factory] (newFixedThreadPool n)))

(defn newSingleThreadExecutor ([] (tpe/-new "single")) ([factory] (tpe/-new "single")))
(defn newCachedThreadPool ([] (tpe/-new "cached")) ([factory] (tpe/-new "cached")))
(defn newWorkStealingPool ([] (tpe/-new "work-stealing")) ([parallelism] (tpe/-new "work-stealing")))
(defn newVirtualThreadPerTaskExecutor [] (tpe/-new "virtual"))
(defn newThreadPerTaskExecutor [factory] (tpe/-new "thread-per-task"))
(defn newScheduledThreadPool ([n] (tpe/-new "scheduled")) ([n factory] (tpe/-new "scheduled")))
(defn newSingleThreadScheduledExecutor ([] (tpe/-new "scheduled")) ([factory] (tpe/-new "scheduled")))
(defn unconfigurableExecutorService [ex] ex)

(defn callable
  "Executors/callable: a Callable (a ValueScript fn) running the Runnable and answering result (nil by default)"
  ([task] (callable task nil))
  ([task result] (fn [] (ft/-call-task task) result)))
