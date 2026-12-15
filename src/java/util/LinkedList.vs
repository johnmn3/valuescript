(ns java.util.LinkedList
  "java.util.LinkedList — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): java.util.AbstractList's List methods (a
   mutable vector in an atom) plus the Deque methods — offer / poll / peek at either end, push / pop, element,
   descendingIterator. Index errors carry LinkedList's own message (Index: 3, Size: 0)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractList :as al]
            [java.util.AbstractSequentialList]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]
            [java.util.NoSuchElementException]))

(defn -check-element-index [v index]
  (when (or (not (integer? index)) (< index 0) (>= index (count v)))
    (i/throw! "java.lang.IndexOutOfBoundsException" (str "Index: " index ", Size: " (count v)))))

(defn -poll-first! [this]
  (let [v (al/-v this)] (if (empty? v) nil (do (al/-set-v! this (rest v)) (first v)))))
(defn -poll-last! [this]
  (let [v (al/-v this)] (if (empty? v) nil (do (al/-set-v! this (pop v)) (peek v)))))
(defn -remove-last-occurrence! [this x]
  (let [v (al/-v this)
        k (loop [k (- (count v) 1)] (cond (< k 0) -1 (ac/-java-equals x (nth v k)) k :else (recur (- k 1))))]
    (if (< k 0) false (do (al/-set-v! this (al/-drop-at v k)) true))))

(i/register-class! "java.util.LinkedList"
  {:super "java.util.AbstractSequentialList"
   :interfaces ["java.util.List" "java.util.Deque" "java.util.Queue" "java.lang.Cloneable" "java.io.Serializable"
                "java.util.SequencedCollection" "java.util.Collection" "java.lang.Iterable"]
   :ctor (fn ([] (al/-new "java.util.LinkedList" [])) ([c] (al/-from "java.util.LinkedList" c)))
   :methods
   {"get"         (fn [this index] (let [v (al/-v this)] (-check-element-index v index) (nth v index)))
    "set"         (fn [this index x] (let [v (al/-v this)] (-check-element-index v index) (al/-set-v! this (assoc v index x)) (nth v index)))
    "remove"      (fn
                    ([this] (al/-first-or-throw this) (-poll-first! this))
                    ([this x] (if (integer? x)
                                (let [v (al/-v this)] (-check-element-index v x) (al/-remove-at! this x))
                                (al/-remove-element! this x))))
    "offer"       (fn [this x] (al/-set-v! this (conj (al/-v this) x)) true)
    "offerFirst"  (fn [this x] (al/-set-v! this (cons x (al/-v this))) true)
    "offerLast"   (fn [this x] (al/-set-v! this (conj (al/-v this) x)) true)
    "push"        (fn [this x] (al/-set-v! this (cons x (al/-v this))) nil)
    "pop"         (fn [this] (al/-first-or-throw this) (-poll-first! this))
    "element"     (fn [this] (al/-first-or-throw this))
    "poll"        (fn [this] (-poll-first! this))
    "pollFirst"   (fn [this] (-poll-first! this))
    "pollLast"    (fn [this] (-poll-last! this))
    "peek"        (fn [this] (first (al/-v this)))
    "peekFirst"   (fn [this] (first (al/-v this)))
    "peekLast"    (fn [this] (peek (al/-v this)))
    "descendingIterator" (fn [this] (it/-over (reverse (al/-v this)) (fn [x] (-remove-last-occurrence! this x))))
    "removeFirstOccurrence" (fn [this x] (al/-remove-element! this x))
    "removeLastOccurrence" (fn [this x] (-remove-last-occurrence! this x))}})
