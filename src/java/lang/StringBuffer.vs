(ns java.lang.StringBuffer
  "java.lang.StringBuffer — java.lang.StringBuilder's synchronized twin (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): the same methods (registered on java.lang.AbstractStringBuilder by
   java.lang.StringBuilder's file), a class of its own. A single-threaded host needs no locking." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.StringBuilder :as sb]))

(i/register-class! "java.lang.StringBuffer"
  {:super "java.lang.AbstractStringBuilder"
   :interfaces ["java.io.Serializable" "java.lang.Comparable" "java.lang.CharSequence"]
   :ctor (sb/ctor "java.lang.StringBuffer")})
