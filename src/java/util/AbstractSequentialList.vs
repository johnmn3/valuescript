(ns java.util.AbstractSequentialList
  "java.util.AbstractSequentialList — java.util.LinkedList's superclass (UP1 A6c; A6-CONTRACT.md §4): java.util.AbstractList's
   methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractList]))

(i/register-class! "java.util.AbstractSequentialList"
  {:super "java.util.AbstractList"
   :interfaces []})
