(ns java.util.Vector
  "java.util.Vector — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): java.util.AbstractList's List methods (a mutable
   vector in an atom; one thread, so synchronization is moot) plus the legacy names — addElement, elementAt,
   firstElement / lastElement (NoSuchElementException when empty), removeElement(At), insertElementAt,
   setElementAt, removeAllElements, elements (an Enumeration), capacity. java.util.Stack extends it." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractList :as al]
            [java.util.Enumeration :as en]
            [java.util.NoSuchElementException]))

(defn -ctor [fqcn]
  (fn
    ([] (al/-new fqcn []))
    ([x] (if (number? x)
           (if (< x 0) (i/throw! "java.lang.IllegalArgumentException" (str "Illegal Capacity: " x)) (al/-new fqcn []))
           (al/-from fqcn x)))
    ([capacity increment] (al/-new fqcn []))))

(defn -m [mname] (get al/-methods mname))

(def -legacy
  {"addElement"        (fn [this x] (al/-set-v! this (conj (al/-v this) x)) nil)
   "elementAt"         (fn [this k] ((-m "get") this k))
   "firstElement"      (fn [this] (let [v (al/-v this)] (if (empty? v) (i/throw! "java.util.NoSuchElementException" nil) (first v))))
   "lastElement"       (fn [this] (let [v (al/-v this)] (if (empty? v) (i/throw! "java.util.NoSuchElementException" nil) (peek v))))
   "removeElement"     (fn [this x] (al/-remove-element! this x))
   "removeElementAt"   (fn [this k] (al/-remove-at! this k) nil)
   "insertElementAt"   (fn [this x k] ((-m "add") this k x) nil)
   "setElementAt"      (fn [this x k] ((-m "set") this k x) nil)
   "removeAllElements" (fn [this] (al/-set-v! this []))
   "elements"          (fn [this] (en/-over (al/-v this)))
   "capacity"          (fn [this] (max 10 (count (al/-v this))))})

(i/register-class! "java.util.Vector"
  {:super "java.util.AbstractList"
   :interfaces ["java.util.List" "java.util.RandomAccess" "java.lang.Cloneable" "java.io.Serializable"
                "java.util.Collection" "java.lang.Iterable"]
   :ctor (-ctor "java.util.Vector")
   :methods -legacy})
