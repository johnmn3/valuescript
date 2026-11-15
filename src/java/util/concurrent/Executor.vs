(ns java.util.concurrent.Executor
  "java.util.concurrent.Executor — the execute interface (UP1 A6c; A6-CONTRACT.md §4): an interface, registered so Class/forName,
   instance? and supers know it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.Executor"
  {:super nil
   :interfaces []})
