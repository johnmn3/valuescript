(ns java.util.Map$Entry
  "java.util.Map$Entry — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). A map entry is ValueScript's own: the [k v]
   2-vector every map's seq answers (key / val / destructuring read it; .getKey / .getValue on it are the methods
   of VS's own values, packet A6a). This file carries the interface and its static comparators." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]))

(defn comparingByKey
  "Map.Entry/comparingByKey: entries by key, in natural order or by the comparator given"
  ([] (fn [a b] (compare (first a) (first b))))
  ([c] (fn [a b] (ac/-compare-with c (first a) (first b)))))

(defn comparingByValue
  "Map.Entry/comparingByValue: entries by value, in natural order or by the comparator given"
  ([] (fn [a b] (compare (second a) (second b))))
  ([c] (fn [a b] (ac/-compare-with c (second a) (second b)))))

(defn copyOf
  "Map.Entry/copyOf: an unmodifiable [k v] of an entry"
  [e]
  [(first e) (second e)])

(i/register-class! "java.util.Map$Entry"
  {:super nil
   :interfaces []})
