(ns java.util.concurrent.ExecutionException
  "java.util.concurrent.ExecutionException — a task's failure, as Future.get and invokeAny throw it: its cause is the task's throwable (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.ExecutionException"
  {:super "java.lang.Exception"
   :interfaces []})
