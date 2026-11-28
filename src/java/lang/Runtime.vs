(ns java.lang.Runtime
  "java.lang.Runtime — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md): one runtime; its processors are the run's workers — core's
   available-processors, which the mesh link points at the worker count (every `vs` run is multi-threaded, a worker a
   core; MEASURED before, 2026-11-27: a constant 1 here, so a program sizing its pool by
   (.availableProcessors (Runtime/getRuntime)) saw one processor on a 4-worker run whose (available-processors) was 4);
   exit and halt are the program-runtime arm prog:System/exit." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]))

(def the-runtime {:vs-type "java.lang.Runtime"})

(defn getRuntime [] the-runtime)
(defn version [] "21")

(i/register-class! "java.lang.Runtime"
  {:super "java.lang.Object"
   :interfaces []
   :methods {"availableProcessors" (fn [this] (clojure.core/available-processors))
             "maxMemory"           (fn [this] 4294967296)
             "totalMemory"         (fn [this] 4294967296)
             "freeMemory"          (fn [this] 4294967296)
             "gc"                  (fn [this] nil)
             "exit"                (fn [this status] (arm/exit status))
             "halt"                (fn [this status] (arm/exit status))
             "addShutdownHook"     (fn [this t] nil)
             "removeShutdownHook"  (fn [this t] false)}})
