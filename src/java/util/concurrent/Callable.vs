(ns java.util.concurrent.Callable
  "java.util.concurrent.Callable — a task answering a value (call); a ValueScript fn is taken as one (UP1 A6c; A6-CONTRACT.md §4): an interface, registered so Class/forName,
   instance? and supers know it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.Callable"
  {:super nil
   :interfaces []})
