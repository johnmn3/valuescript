(ns java.util.ArrayDeque
  "java.util.ArrayDeque — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): a double-ended queue over a vector in an atom
   ({:vs-type \"java.util.ArrayDeque\" :state <atom>}, mutable as the JDK's) refusing nil elements
   (NullPointerException) — add / offer / push and remove / poll / pop / peek at either end (the throwing forms raise
   NoSuchElementException when empty), element, contains, iterator / descendingIterator, size, clear, toString." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractList :as al]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]
            [java.util.NoSuchElementException]))

(defn -nn [x] (when (nil? x) (i/throw! "java.lang.NullPointerException" nil)) x)
(defn -add-first! [this x] (al/-set-v! this (cons (-nn x) (al/-v this))))
(defn -add-last! [this x] (al/-set-v! this (conj (al/-v this) (-nn x))))
(defn -poll-first! [this] (let [v (al/-v this)] (if (empty? v) nil (do (al/-set-v! this (rest v)) (first v)))))
(defn -poll-last! [this] (let [v (al/-v this)] (if (empty? v) nil (do (al/-set-v! this (pop v)) (peek v)))))
(defn -or-throw [x] (if (nil? x) (i/throw! "java.util.NoSuchElementException" nil) x))
(defn -m [mname] (get al/-methods mname))

(i/register-class! "java.util.ArrayDeque"
  {:super "java.util.AbstractCollection"
   :interfaces ["java.util.Deque" "java.util.Queue" "java.lang.Cloneable" "java.io.Serializable"
                "java.util.SequencedCollection" "java.util.Collection" "java.lang.Iterable"]
   :ctor (fn ([] (al/-new "java.util.ArrayDeque" []))
             ([x] (if (number? x)
                    (al/-new "java.util.ArrayDeque" [])
                    (let [d (al/-new "java.util.ArrayDeque" [])] (doseq [e (ac/-items x)] (-add-last! d e)) d))))
   :methods
   {"add"         (fn [this x] (-add-last! this x) true)
    "addFirst"    (fn [this x] (-add-first! this x))
    "addLast"     (fn [this x] (-add-last! this x))
    "offer"       (fn [this x] (-add-last! this x) true)
    "offerFirst"  (fn [this x] (-add-first! this x) true)
    "offerLast"   (fn [this x] (-add-last! this x) true)
    "push"        (fn [this x] (-add-first! this x))
    "pop"         (fn [this] (-or-throw (-poll-first! this)))
    "poll"        (fn [this] (-poll-first! this))
    "pollFirst"   (fn [this] (-poll-first! this))
    "pollLast"    (fn [this] (-poll-last! this))
    "remove"      (fn ([this] (-or-throw (-poll-first! this))) ([this x] (al/-remove-element! this x)))
    "removeFirst" (fn [this] (-or-throw (-poll-first! this)))
    "removeLast"  (fn [this] (-or-throw (-poll-last! this)))
    "peek"        (fn [this] (first (al/-v this)))
    "peekFirst"   (fn [this] (first (al/-v this)))
    "peekLast"    (fn [this] (peek (al/-v this)))
    "element"     (fn [this] (-or-throw (first (al/-v this))))
    "getFirst"    (fn [this] (-or-throw (first (al/-v this))))
    "getLast"     (fn [this] (-or-throw (peek (al/-v this))))
    "removeFirstOccurrence" (fn [this x] (al/-remove-element! this x))
    "size"        (-m "size")
    "isEmpty"     (-m "isEmpty")
    "contains"    (-m "contains")
    "clear"       (-m "clear")
    "toArray"     (-m "toArray")
    "forEach"     (-m "forEach")
    "iterator"    (-m "iterator")
    "descendingIterator" (fn [this] (it/-over (reverse (al/-v this)) nil))
    "toString"    (-m "toString")
    "clone"       (-m "clone")}})
