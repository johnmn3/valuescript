(ns java.util.concurrent.CancellationException
  "java.util.concurrent.CancellationException — the result of a cancelled task (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.CancellationException"
  {:super "java.lang.IllegalStateException"
   :interfaces []})
