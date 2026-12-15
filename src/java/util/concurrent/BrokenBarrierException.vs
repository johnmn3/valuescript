(ns java.util.concurrent.BrokenBarrierException
  "java.util.concurrent.BrokenBarrierException — a barrier broken while waiting (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.BrokenBarrierException"
  {:super "java.lang.Exception"
   :interfaces []})
