(ns clojure.lang.AFn
  "clojure.lang.AFn — the IFn methods of everything callable (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): a fn (clojure.lang.AFunction), a vector, a map, a set and a symbol all
   extend AFn, so (.invoke f a) calls it, (.applyTo f s) applies it, and it is a Callable, a Runnable and (a
   fn) a java.util.Comparator." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentVector]))

(defn compare-by
  "AFunction.compare: the fn's answer as an int, a boolean read as (f a b) ? -1 : (f b a) ? 1 : 0"
  [f a b]
  (let [r (f a b)]
    (cond (true? r) -1
          (or (false? r) (nil? r)) (if (f b a) 1 0)
          :else (unchecked-int r))))                                ; Number.intValue (a long wraps, a double truncates)

(def fn-methods
  {"invoke"  (fn ([this] (this)) ([this a] (this a)) ([this a b] (this a b)) ([this a b c] (this a b c))
                 ([this a b c d] (this a b c d)) ([this a b c d e] (this a b c d e)))
   "applyTo" (fn [this args] (apply this (seq args)))
   "call"    (fn [this] (this))
   "run"     (fn [this] (this) nil)
   "compare" (fn [this a b] (compare-by this a b))})

(i/register-class! "clojure.lang.AFn" {:super "java.lang.Object" :interfaces ["clojure.lang.IFn"] :methods fn-methods})
