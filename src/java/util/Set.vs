(ns java.util.Set
  "java.util.Set — the interface and its statics (UP1 A6c; A6-CONTRACT.md §4). Set/of and Set/copyOf answer the JDK's
   unmodifiable set as ValueScript's own immutable set; Set/of refuses a nil (NullPointerException) or a duplicate
   (IllegalArgumentException \"duplicate element: x\") as the JDK's does." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]))

(defn -set-of [xs]
  (reduce (fn [s x]
            (cond (nil? x) (i/throw! "java.lang.NullPointerException" nil)
                  (contains? s x) (i/throw! "java.lang.IllegalArgumentException" (str "duplicate element: " (ac/-java-str x)))
                  :else (conj s x)))
          #{} xs))

(defn of
  "Set/of (one collection argument is its elements: Clojure passes a Java varargs call its array)"
  ([] #{})
  ([a] (if (and (not (map? a)) (or (vector? a) (seq? a) (< 0 (vs.core/rt-arr-kind a)))) (-set-of a) (-set-of [a])))
  ([a b & more] (-set-of (concat [a b] more))))

(defn copyOf
  "Set/copyOf: the collection's distinct elements as an unmodifiable set"
  [c]
  (when (nil? c) (i/throw! "java.lang.NullPointerException" nil))
  (reduce (fn [s x] (if (nil? x) (i/throw! "java.lang.NullPointerException" nil) (conj s x))) #{} (ac/-items c)))

(i/register-class! "java.util.Set"
  {:super nil
   :interfaces ["java.util.Collection" "java.lang.Iterable"]})
