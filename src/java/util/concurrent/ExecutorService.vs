(ns java.util.concurrent.ExecutorService
  "java.util.concurrent.ExecutorService — an executor's interface (submit, invokeAll, shutdown …); java.util.concurrent.ThreadPoolExecutor implements it (UP1 A6c; A6-CONTRACT.md §4): an interface, registered so Class/forName,
   instance? and supers know it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.ExecutorService"
  {:super nil
   :interfaces ["java.util.concurrent.Executor" "java.lang.AutoCloseable"]})
