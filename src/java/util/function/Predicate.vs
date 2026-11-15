(ns java.util.function.Predicate
  "java.util.function.Predicate — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): what Pattern.asPredicate and other
   JDK methods answer. A Predicate value is {:vs-type \"java.util.function.Predicate\" :fn f}; test calls f. A
   ValueScript fn passed where a Predicate is taken (and, or) is tested by calling it." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -of
  "the Predicate testing with the one-argument fn f"
  [f]
  (i/new-object "java.util.function.Predicate" {:fn f}))

(defn -test
  "p's test of x: a Predicate's fn, a ValueScript fn called directly, else p's own test method"
  [p x]
  (cond (fn? p) (boolean (p x))
        (and (map? p) (= (get p :vs-type) "java.util.function.Predicate")) (boolean ((get p :fn) x))
        :else (boolean (i/invoke p "test" x))))

(defn isEqual
  "Predicate/isEqual: the predicate (= t x)"
  [t]
  (-of (fn [x] (= t x))))

(i/register-class! "java.util.function.Predicate"
  {:super "java.lang.Object"
   :interfaces []
   :methods {"test"   (fn [this x] (-test this x))
             "negate" (fn [this] (-of (fn [x] (if (-test this x) false true))))
             "and"    (fn [this o] (-of (fn [x] (and (-test this x) (-test o x)))))
             "or"     (fn [this o] (-of (fn [x] (or (-test this x) (-test o x)))))}})
