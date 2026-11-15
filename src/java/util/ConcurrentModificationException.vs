(ns java.util.ConcurrentModificationException
  "java.util.ConcurrentModificationException — a collection changed under an iterator walking it (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.ConcurrentModificationException"
  {:super "java.lang.RuntimeException"
   :interfaces []})
