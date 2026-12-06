(ns java.util.LinkedHashSet
  "java.util.LinkedHashSet — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): a HashSet iterating in insertion order
   (java.util.AbstractSet's sets all do), with the SequencedSet ends." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractSet :as as]
            [java.util.HashSet :as hs]
            [java.util.NoSuchElementException]))

(defn -end [this f]
  (let [es (as/-elems this)] (if (empty? es) (i/throw! "java.util.NoSuchElementException" nil) (f es))))

(i/register-class! "java.util.LinkedHashSet"
  {:super "java.util.HashSet"
   :interfaces ["java.util.SequencedSet" "java.util.Set" "java.lang.Cloneable" "java.io.Serializable"
                "java.util.Collection" "java.lang.Iterable"]
   :ctor (hs/-ctor "java.util.LinkedHashSet")
   :methods {"getFirst"    (fn [this] (-end this first))
             "getLast"     (fn [this] (-end this peek))
             "removeFirst" (fn [this] (let [x (-end this first)] (as/-remove! this x) x))
             "removeLast"  (fn [this] (let [x (-end this peek)] (as/-remove! this x) x))}})
