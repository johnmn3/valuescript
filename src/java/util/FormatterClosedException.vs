(ns java.util.FormatterClosedException
  "java.util.FormatterClosedException — a closed Formatter used (UP1 A6c; A6-CONTRACT.md §4): an
   IllegalStateException; Throwable's constructors serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.FormatterClosedException"
  {:super "java.lang.IllegalStateException"
   :interfaces []})
