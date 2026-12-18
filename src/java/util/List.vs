(ns java.util.List
  "java.util.List — the interface and its statics (UP1 A6c; A6-CONTRACT.md §4). List/of and List/copyOf answer the
   JDK's unmodifiable list as ValueScript's own immutable vector (value-equal, seqable, refusing nil elements with
   NullPointerException as the JDK's does); the mutable lists are java.util.ArrayList / LinkedList." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]))

(defn -no-nils [xs]
  (doseq [x xs] (when (nil? x) (i/throw! "java.lang.NullPointerException" nil)))
  (vec xs))

(defn of
  "List/of: an unmodifiable list of the elements (one collection argument is its elements: Clojure passes a
   Java varargs call its array)"
  ([] [])
  ([a] (if (and (not (map? a)) (or (vector? a) (seq? a) (< 0 (vs.core/rt-arr-kind a)))) (-no-nils a) (-no-nils [a])))
  ([a b & more] (-no-nils (concat [a b] more))))

(defn copyOf
  "List/copyOf: the collection's elements as an unmodifiable list"
  [c]
  (when (nil? c) (i/throw! "java.lang.NullPointerException" nil))
  (-no-nils (ac/-items c)))

(i/register-class! "java.util.List"
  {:super nil
   :interfaces ["java.util.SequencedCollection" "java.util.Collection" "java.lang.Iterable"]})
