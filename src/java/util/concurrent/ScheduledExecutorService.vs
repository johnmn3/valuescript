(ns java.util.concurrent.ScheduledExecutorService
  "java.util.concurrent.ScheduledExecutorService — an executor that schedules; java.util.concurrent.ThreadPoolExecutor implements it (UP1 A6c; A6-CONTRACT.md §4): an interface, registered so Class/forName,
   instance? and supers know it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.ScheduledExecutorService"
  {:super nil
   :interfaces ["java.util.concurrent.ExecutorService"]})
