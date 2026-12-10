(ns java.util.Stack
  "java.util.Stack — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): a java.util.Vector whose end is the top — push,
   pop / peek (EmptyStackException when empty), empty, search (1-based distance from the top, -1 when absent)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractList :as al]
            [java.util.AbstractCollection :as ac]
            [java.util.Vector]
            [java.util.EmptyStackException]))

(defn -top [this]
  (let [v (al/-v this)] (if (empty? v) (i/throw! "java.util.EmptyStackException" nil) (peek v))))

(i/register-class! "java.util.Stack"
  {:super "java.util.Vector"
   :interfaces ["java.util.List" "java.util.RandomAccess" "java.lang.Cloneable" "java.io.Serializable"
                "java.util.Collection" "java.lang.Iterable"]
   :ctor (fn [] (al/-new "java.util.Stack" []))
   :methods
   {"push"   (fn [this x] (al/-set-v! this (conj (al/-v this) x)) x)
    "pop"    (fn [this] (let [x (-top this)] (al/-set-v! this (pop (al/-v this))) x))
    "peek"   (fn [this] (-top this))
    "empty"  (fn [this] (empty? (al/-v this)))
    "search" (fn [this x]
               (let [v (al/-v this)
                     k (loop [k (- (count v) 1)] (cond (< k 0) -1 (ac/-java-equals x (nth v k)) k :else (recur (- k 1))))]
                 (if (< k 0) -1 (- (count v) k))))}})
