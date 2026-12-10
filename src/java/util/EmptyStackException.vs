(ns java.util.EmptyStackException
  "java.util.EmptyStackException — pop / peek of an empty java.util.Stack (UP1 A6c; A6-CONTRACT.md §4): a
   RuntimeException with no message; Throwable's constructors serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.EmptyStackException"
  {:super "java.lang.RuntimeException"
   :interfaces []})
