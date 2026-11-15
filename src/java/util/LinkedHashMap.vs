(ns java.util.LinkedHashMap
  "java.util.LinkedHashMap — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): a HashMap iterating in insertion order
   (java.util.AbstractMap's maps all do). Named limit: access order (the three-argument constructor's true) and
   removeEldestEntry (an override needs a subclass) are not carried." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractMap :as am]
            [java.util.HashMap :as hm]))

(defn -first-or-nil [this] (first (am/-entries (am/-st this))))
(defn -last-or-nil [this] (last (am/-entries (am/-st this))))

(i/register-class! "java.util.LinkedHashMap"
  {:super "java.util.HashMap"
   :interfaces ["java.util.Map" "java.util.SequencedMap" "java.lang.Cloneable" "java.io.Serializable"]
   :ctor (hm/-ctor "java.util.LinkedHashMap")
   :methods
   {"firstEntry"     (fn [this] (-first-or-nil this))
    "lastEntry"      (fn [this] (-last-or-nil this))
    "pollFirstEntry" (fn [this] (let [e (-first-or-nil this)] (when (not (nil? e)) (am/-remove! this (first e))) e))
    "pollLastEntry"  (fn [this] (let [e (-last-or-nil this)] (when (not (nil? e)) (am/-remove! this (first e))) e))
    "sequencedKeySet" (fn [this] (mapv first (am/-entries (am/-st this))))
    "sequencedValues" (fn [this] (mapv second (am/-entries (am/-st this))))
    "sequencedEntrySet" (fn [this] (am/-entries (am/-st this)))}})
