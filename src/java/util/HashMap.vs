(ns java.util.HashMap
  "java.util.HashMap — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): every Map method is java.util.AbstractMap's
   (see there: a mutable map in an atom; keySet / values / entrySet snapshots; insertion-order iteration, not the
   JDK's hash-bucket order). nil keys and values are allowed, as the JDK's HashMap allows them." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractMap :as am]))

(defn -ctor
  "the constructors of a hash-ordered map class: () (int capacity) (int capacity, float load) (Map m)"
  [fqcn]
  (fn
    ([] (am/-new fqcn false nil))
    ([x] (if (number? x)
           (if (< x 0)
             (i/throw! "java.lang.IllegalArgumentException" (str "Illegal initial capacity: " x))
             (am/-new fqcn false nil))
           (am/-from fqcn false nil x)))
    ([capacity load] (am/-new fqcn false nil))
    ([capacity load access-order] (am/-new fqcn false nil))))

(i/register-class! "java.util.HashMap"
  {:super "java.util.AbstractMap"
   :interfaces ["java.util.Map" "java.lang.Cloneable" "java.io.Serializable"]
   :ctor (-ctor "java.util.HashMap")})
