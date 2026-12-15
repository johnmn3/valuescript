(ns java.util.concurrent.CompletionException
  "java.util.concurrent.CompletionException — a failure while completing a result (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.CompletionException"
  {:super "java.lang.RuntimeException"
   :interfaces []})
