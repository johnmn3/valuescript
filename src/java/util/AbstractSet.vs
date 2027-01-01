(ns java.util.AbstractSet
  "java.util.AbstractSet — every java.util.Set method, once, for the set shims (UP1 A6c; A6-CONTRACT.md §4):
   java.util.HashSet, LinkedHashSet and TreeSet register as its subclasses. A set is java.util.AbstractMap's state
   with the elements as keys — insertion order (HashSet, LinkedHashSet) or comparator order (TreeSet) — in an atom:
   {:vs-type \"<fqcn>\" :state <atom>}, mutable as the JDK's. equals compares with any Set (a set shim, or a
   ValueScript set). Named limit: HashSet iterates in insertion order, not the JDK's hash order." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]
            [java.util.AbstractMap :as am]
            [java.util.Iterator :as it]))

(defn -st [this] (deref (i/field this :state)))
(defn -elems [this] (mapv first (am/-entries (-st this))))
(defn -has? [this x] (not (nil? (am/-find (-st this) x))))

(defn -add! [this x]
  (if (-has? this x) false (do (swap! (i/field this :state) (fn [st] (am/-put st x true))) true)))
(defn -remove! [this x]
  (if (-has? this x) (do (swap! (i/field this :state) (fn [st] (am/-del st x))) true) false))

(defn -new
  "an empty set of class fqcn (sorted? with comparator cmp, nil for natural order)"
  [fqcn sorted? cmp]
  (i/new-opaque fqcn {:state (atom (am/-empty-state sorted? cmp))}))

(defn -from
  "a set of class fqcn holding the elements of the collection c (NullPointerException for nil)"
  [fqcn sorted? cmp c]
  (when (nil? c) (i/throw! "java.lang.NullPointerException" nil))
  (let [s (-new fqcn sorted? cmp)]
    (doseq [x (ac/-items c)] (-add! s x))
    s))

(defn -set-items
  "the elements of o when o is a Set (a set shim, or a ValueScript set), else nil"
  [o]
  (cond (nil? o) nil
        (and (ac/-shim? o) (i/instance-of? "java.util.Set" o)) (ac/-items o)
        (set? o) (vec o)
        :else nil))

(defn -equals [this o]
  (or (identical? this o)
      (let [b (-set-items o)]
        (and (not (nil? b)) (= (count b) (count (-elems this))) (every? (fn [x] (-has? this x)) b)))))

(def -methods
  {"size"        (fn [this] (am/-count (-st this)))
   "isEmpty"     (fn [this] (= 0 (am/-count (-st this))))
   "contains"    (fn [this x] (-has? this x))
   "add"         (fn [this x] (-add! this x))
   "remove"      (fn [this x] (-remove! this x))
   "clear"       (fn [this] (swap! (i/field this :state) am/-clear) nil)
   "addAll"      (fn [this c] (reduce (fn [changed x] (or (-add! this x) changed)) false (ac/-items c)))
   "removeAll"   (fn [this c] (reduce (fn [changed x] (or (-remove! this x) changed)) false (ac/-items c)))
   "retainAll"   (fn [this c] (let [keep (ac/-items c)]
                                (reduce (fn [changed x] (if (ac/-contains? keep x) changed (or (-remove! this x) changed)))
                                        false (-elems this))))
   "removeIf"    (fn [this p] (reduce (fn [changed x] (if (true? (boolean (ac/-fn1 p x "test"))) (or (-remove! this x) changed) changed))
                                      false (-elems this)))
   "containsAll" (fn [this c] (every? (fn [x] (-has? this x)) (ac/-items c)))
   "iterator"    (fn [this] (it/-over (-elems this) (fn [x] (-remove! this x))))
   "toArray"     (fn ([this] (-elems this)) ([this a] (-elems this)))
   "forEach"     (fn [this f] (doseq [x (-elems this)] (ac/-fn1 f x "accept")) nil)
   "equals"      (fn [this o] (-equals this o))
   "hashCode"    (fn [this] (ac/-set-hash (-elems this)))
   "toString"    (fn [this] (ac/-to-string this (-elems this)))
   "clone"       (fn [this] (i/new-opaque (i/class-name-of this) {:state (atom (-st this))}))})

(i/register-class! "java.util.AbstractSet"
  {:super "java.util.AbstractCollection"
   :interfaces ["java.util.Set" "java.util.Collection" "java.lang.Iterable"]
   :methods -methods})
