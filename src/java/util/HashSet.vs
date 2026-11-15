(ns java.util.HashSet
  "java.util.HashSet — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): every Set method is java.util.AbstractSet's (a
   mutable set in an atom; insertion-order iteration, not the JDK's hash order)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractSet :as as]))

(defn -ctor [fqcn]
  (fn
    ([] (as/-new fqcn false nil))
    ([x] (if (number? x)
           (if (< x 0) (i/throw! "java.lang.IllegalArgumentException" (str "Illegal initial capacity: " x)) (as/-new fqcn false nil))
           (as/-from fqcn false nil x)))
    ([capacity load] (as/-new fqcn false nil))))

(i/register-class! "java.util.HashSet"
  {:super "java.util.AbstractSet"
   :interfaces ["java.util.Set" "java.lang.Cloneable" "java.io.Serializable" "java.util.Collection" "java.lang.Iterable"]
   :ctor (-ctor "java.util.HashSet")})
