(ns java.util.NoSuchElementException
  "java.util.NoSuchElementException — an element asked of an iterator, enumeration or empty collection that has none (UP1 A6c; A6-CONTRACT.md §4). A Throwable: Throwable's four constructors
   (vs.interop/construct) and its methods serve it." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.util.NoSuchElementException"
  {:super "java.lang.RuntimeException"
   :interfaces []})
