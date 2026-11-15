(ns java.util.Collection
  "java.util.Collection — the interface (UP1 A6c; A6-CONTRACT.md §4), registered so Class/forName, instance? and
   supers know it; java.util.AbstractCollection carries the shims' implementation." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.Collection"
  {:super nil
   :interfaces ["java.lang.Iterable"]})
