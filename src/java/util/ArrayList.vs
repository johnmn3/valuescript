(ns java.util.ArrayList
  "java.util.ArrayList — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): every List method is java.util.AbstractList's
   (see there: a mutable list in an atom, the JDK's index messages, snapshots for toArray / subList)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractList :as al]))

(i/register-class! "java.util.ArrayList"
  {:super "java.util.AbstractList"
   :interfaces ["java.util.List" "java.util.RandomAccess" "java.lang.Cloneable" "java.io.Serializable"
                "java.util.SequencedCollection" "java.util.Collection" "java.lang.Iterable"]
   :ctor (fn
           ([] (al/-new "java.util.ArrayList" []))
           ([x] (if (number? x)
                  (if (< x 0)
                    (i/throw! "java.lang.IllegalArgumentException" (str "Illegal Capacity: " x))
                    (al/-new "java.util.ArrayList" []))
                  (al/-from "java.util.ArrayList" x))))})
