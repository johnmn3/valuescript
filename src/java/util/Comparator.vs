(ns java.util.Comparator
  "java.util.Comparator — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). A comparator is a ValueScript fn of two
   arguments (Clojure's fns are Comparators: an int answer, or a boolean meaning less-than, as AFunction.compare
   reads it) or a shim answering compare. The statics answer fns; the default methods — compare, reversed,
   thenComparing* — are registered on the interface, so (.reversed f) reaches them for any fn through
   clojure.lang.AFunction's interfaces (vs.interop's builtin lists java.util.Comparator among them)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]))

(defn -key-cmp
  "the comparator of the keys key-fn extracts, by cmp (nil: natural order)"
  [key-fn cmp]
  (fn [a b] (ac/-compare-with cmp (ac/-fn1 key-fn a "apply") (ac/-fn1 key-fn b "apply"))))

(defn naturalOrder [] (fn [a b] (compare a b)))
(defn reverseOrder [] (fn [a b] (compare b a)))
(defn comparing ([key-fn] (-key-cmp key-fn nil)) ([key-fn cmp] (-key-cmp key-fn cmp)))
(defn comparingInt [key-fn] (-key-cmp key-fn nil))
(defn comparingLong [key-fn] (-key-cmp key-fn nil))
(defn comparingDouble [key-fn] (-key-cmp key-fn nil))

(defn -nulls [nil-first? cmp]
  (fn [a b]
    (cond (and (nil? a) (nil? b)) 0
          (nil? a) (if nil-first? -1 1)
          (nil? b) (if nil-first? 1 -1)
          (nil? cmp) 0
          :else (ac/-compare-with cmp a b))))

(defn nullsFirst [cmp] (-nulls true cmp))
(defn nullsLast [cmp] (-nulls false cmp))

(defn -then [this other]
  (fn [a b] (let [r (ac/-compare-with this a b)] (if (= r 0) (ac/-compare-with other a b) r))))

(i/register-class! "java.util.Comparator"
  {:super nil
   :interfaces []
   :methods
   {"compare"            (fn [this a b] (ac/-compare-with this a b))
    "reversed"           (fn [this] (fn [a b] (ac/-compare-with this b a)))
    "thenComparing"      (fn ([this other] (-then this other))
                             ([this key-fn cmp] (-then this (-key-cmp key-fn cmp))))
    "thenComparingInt"   (fn [this key-fn] (-then this (-key-cmp key-fn nil)))
    "thenComparingLong"  (fn [this key-fn] (-then this (-key-cmp key-fn nil)))
    "thenComparingDouble" (fn [this key-fn] (-then this (-key-cmp key-fn nil)))}})
