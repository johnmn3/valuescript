(ns java.lang.Runtime
  "java.lang.Runtime — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md): one runtime, one processor (a single-threaded host, as clinj's);
   exit and halt are the program-runtime arm prog:System/exit." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]))

(def the-runtime {:vs-type "java.lang.Runtime"})

(defn getRuntime [] the-runtime)
(defn version [] "21")

(i/register-class! "java.lang.Runtime"
  {:super "java.lang.Object"
   :interfaces []
   :methods {"availableProcessors" (fn [this] 1)
             "maxMemory"           (fn [this] 4294967296)
             "totalMemory"         (fn [this] 4294967296)
             "freeMemory"          (fn [this] 4294967296)
             "gc"                  (fn [this] nil)
             "exit"                (fn [this status] (arm/exit status))
             "halt"                (fn [this status] (arm/exit status))
             "addShutdownHook"     (fn [this t] nil)
             "removeShutdownHook"  (fn [this t] false)}})
