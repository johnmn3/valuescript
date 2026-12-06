(ns java.util.concurrent.RejectedExecutionException
  "java.util.concurrent.RejectedExecutionException — a task an executor will not take (after shutdown) (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.RejectedExecutionException"
  {:super "java.lang.RuntimeException"
   :interfaces []})
