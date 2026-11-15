(ns java.util.concurrent.Future
  "java.util.concurrent.Future — a task's result; java.util.concurrent.FutureTask implements it (UP1 A6c; A6-CONTRACT.md §4): an interface, registered so Class/forName,
   instance? and supers know it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.concurrent.Future"
  {:super nil
   :interfaces []})
