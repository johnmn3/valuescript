(ns java.util.concurrent.TimeoutException
  "java.util.concurrent.TimeoutException — a timed wait that ran out (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.TimeoutException"
  {:super "java.lang.Exception"
   :interfaces []})
