(ns clojure.lang.APersistentSet
  "clojure.lang.APersistentSet — the clojure.lang and java.util.Set methods of a ValueScript set (UP1 A6a;
   contract test/up1-conformance/A6-CONTRACT.md): count, size, contains, get, disjoin, cons, seq, isEmpty,
   iterator, meta / withMeta, toString, equiv. hashCode / hasheq are clojure.lang.Util's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentHashSet]
            [clojure.lang.AFn]
            [clojure.lang.SeqIterator :as it]))

(i/register-class! "clojure.lang.APersistentSet"
  {:methods {"count"    (fn [this] (count this))
             "size"     (fn [this] (count this))
             "isEmpty"  (fn [this] (= 0 (count this)))
             "contains" (fn [this x] (contains? this x))
             "get"      (fn [this x] (get this x))
             "disjoin"  (fn [this x] (disj this x))
             "cons"     (fn [this x] (conj this x))
             "seq"      (fn [this] (seq this))
             "empty"    (fn [this] (empty this))
             "iterator" (fn [this] (it/iterator-of this))
             "toArray"  (fn [this] (vec this))
             "meta"     (fn [this] (meta this))
             "withMeta" (fn [this m] (with-meta this m))
             "equiv"    (fn [this o] (= this o))
             "equals"   (fn [this o] (= this o))
             "toString" (fn [this] (pr-str this))}})
