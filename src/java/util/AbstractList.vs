(ns java.util.AbstractList
  "java.util.AbstractList — every java.util.List method, once, for the list shims (UP1 A6c; A6-CONTRACT.md §4):
   java.util.ArrayList and java.util.LinkedList register as its subclasses.

   A list is mutable, as the JDK's is: {:vs-type \"<fqcn>\" :state <atom of a vector>} — every alias sees each add.
   Indexes are checked with the JDK's messages (Index 3 out of bounds for length 0). An integer argument to
   remove is an index, anything else an element (Clojure's reflector answers (.remove al 0) the same way for a long).
   toArray, subList and reversed answer snapshots (subList is a new list, not a view); equals compares content
   with any List — a list shim, or a ValueScript vector, list or seq — element by element (Objects.equals).
   Named limit: (count al) / (seq al) / (nth al i) and the other core seq fns see the instance map, not its
   elements, until core can ask a shim for its items (A6-CONTRACT.md: A6d)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]
            [java.util.NoSuchElementException]))

(defn -v [this] (deref (i/field this :state)))
(defn -set-v! [this v] (reset! (i/field this :state) (vec v)) nil)

(defn -oob [index length]
  (i/throw! "java.lang.IndexOutOfBoundsException" (str "Index " index " out of bounds for length " length)))

(defn -check-index [v index]
  (when (or (not (integer? index)) (< index 0) (>= index (count v))) (-oob index (count v))))

(defn -check-add-index [v index]
  (when (or (not (integer? index)) (< index 0) (> index (count v)))
    (i/throw! "java.lang.IndexOutOfBoundsException" (str "Index: " index ", Size: " (count v)))))

(defn -insert [v index xs] (vec (concat (subvec v 0 index) xs (subvec v index))))
(defn -drop-at [v index] (vec (concat (subvec v 0 index) (subvec v (+ index 1)))))

(defn -new
  "a list of class fqcn holding the elements xs"
  [fqcn xs]
  (i/new-opaque fqcn {:state (atom (vec xs))}))

(defn -from
  "a list of class fqcn holding the elements of the collection c (NullPointerException for nil)"
  [fqcn c]
  (when (nil? c) (i/throw! "java.lang.NullPointerException" nil))
  (-new fqcn (ac/-items c)))

(defn -remove-element! [this x]
  (let [v (-v this) k (ac/-index-of v x)]
    (if (< k 0) false (do (-set-v! this (-drop-at v k)) true))))

(defn -remove-at! [this index]
  (let [v (-v this)]
    (-check-index v index)
    (-set-v! this (-drop-at v index))
    (nth v index)))

(defn -sequential-items
  "the elements of o when o is a List (a list shim, or a ValueScript sequential value), else nil"
  [o]
  (cond (nil? o) nil
        (and (ac/-shim? o) (i/instance-of? "java.util.List" o)) (ac/-items o)
        (and (not (map? o)) (or (vector? o) (seq? o) (list? o))) (vec o)
        :else nil))

(defn -equals [this o]
  (or (identical? this o)
      (let [a (-v this) b (-sequential-items o)]
        (and (not (nil? b)) (= (count a) (count b))
             (every? true? (map (fn [x y] (ac/-java-equals x y)) a b))))))

(defn -sort [v cmp]
  (vec (sort (fn [a b] (ac/-compare-with cmp a b)) v)))

(defn -first-or-throw [this]
  (let [v (-v this)] (if (empty? v) (i/throw! "java.util.NoSuchElementException" nil) (first v))))
(defn -last-or-throw [this]
  (let [v (-v this)] (if (empty? v) (i/throw! "java.util.NoSuchElementException" nil) (peek v))))

(def -methods
  {"size"        (fn [this] (count (-v this)))
   "isEmpty"     (fn [this] (empty? (-v this)))
   "get"         (fn [this index] (let [v (-v this)] (-check-index v index) (nth v index)))
   "set"         (fn [this index x] (let [v (-v this)] (-check-index v index) (-set-v! this (assoc v index x)) (nth v index)))
   "add"         (fn
                   ([this x] (-set-v! this (conj (-v this) x)) true)
                   ([this index x] (let [v (-v this)] (-check-add-index v index) (-set-v! this (-insert v index [x])) nil)))
   "addAll"      (fn
                   ([this c] (let [xs (ac/-items c)] (-set-v! this (concat (-v this) xs)) (not (empty? xs))))
                   ([this index c] (let [v (-v this) xs (ac/-items c)]
                                     (-check-add-index v index)
                                     (-set-v! this (-insert v index xs))
                                     (not (empty? xs)))))
   "remove"      (fn [this x] (if (integer? x) (-remove-at! this x) (-remove-element! this x)))
   "removeAll"   (fn [this c] (let [xs (ac/-items c) v (-v this)
                                    kept (vec (remove (fn [x] (ac/-contains? xs x)) v))]
                                (-set-v! this kept) (not (= (count kept) (count v)))))
   "retainAll"   (fn [this c] (let [xs (ac/-items c) v (-v this)
                                    kept (vec (filter (fn [x] (ac/-contains? xs x)) v))]
                                (-set-v! this kept) (not (= (count kept) (count v)))))
   "removeIf"    (fn [this p] (let [v (-v this)
                                    kept (vec (remove (fn [x] (true? (boolean (ac/-fn1 p x "test")))) v))]
                                (-set-v! this kept) (not (= (count kept) (count v)))))
   "replaceAll"  (fn [this f] (-set-v! this (map (fn [x] (ac/-fn1 f x "apply")) (-v this))))
   "contains"    (fn [this x] (ac/-contains? (-v this) x))
   "containsAll" (fn [this c] (let [v (-v this)] (every? (fn [x] (ac/-contains? v x)) (ac/-items c))))
   "indexOf"     (fn [this x] (ac/-index-of (-v this) x))
   "lastIndexOf" (fn [this x] (let [v (-v this)]
                                (loop [k (- (count v) 1)]
                                  (cond (< k 0) -1 (ac/-java-equals x (nth v k)) k :else (recur (- k 1))))))
   "clear"       (fn [this] (-set-v! this []))
   "iterator"    (fn [this] (it/-over (-v this) (fn [x] (-remove-element! this x))))
   "listIterator" (fn [this] (it/-over (-v this) (fn [x] (-remove-element! this x))))
   "forEach"     (fn [this f] (doseq [x (-v this)] (ac/-fn1 f x "accept")) nil)
   "toArray"     (fn ([this] (-v this)) ([this a] (-v this)))
   "subList"     (fn [this from to]
                   (let [v (-v this)]
                     (cond (< from 0) (i/throw! "java.lang.IndexOutOfBoundsException" (str "fromIndex = " from))
                           (> to (count v)) (i/throw! "java.lang.IndexOutOfBoundsException" (str "toIndex = " to))
                           (> from to) (i/throw! "java.lang.IllegalArgumentException"
                                                 (str "fromIndex(" from ") > toIndex(" to ")"))
                           :else (-new "java.util.ArrayList" (subvec v from to)))))
   "sort"        (fn [this cmp] (-set-v! this (-sort (-v this) cmp)))
   "getFirst"    (fn [this] (-first-or-throw this))
   "getLast"     (fn [this] (-last-or-throw this))
   "removeFirst" (fn [this] (let [x (-first-or-throw this)] (-set-v! this (rest (-v this))) x))
   "removeLast"  (fn [this] (let [x (-last-or-throw this)] (-set-v! this (pop (-v this))) x))
   "addFirst"    (fn [this x] (-set-v! this (cons x (-v this))))
   "addLast"     (fn [this x] (-set-v! this (conj (-v this) x)))
   "reversed"    (fn [this] (-new (i/class-name-of this) (reverse (-v this))))
   "ensureCapacity" (fn [this n] nil)
   "trimToSize"  (fn [this] nil)
   "equals"      (fn [this o] (-equals this o))
   "hashCode"    (fn [this] (ac/-list-hash (-v this)))
   "toString"    (fn [this] (ac/-to-string this (-v this)))
   "clone"       (fn [this] (-new (i/class-name-of this) (-v this)))})

(i/register-class! "java.util.AbstractList"
  {:super "java.util.AbstractCollection"
   :interfaces ["java.util.List" "java.util.SequencedCollection" "java.util.Collection" "java.lang.Iterable"]
   :methods -methods})
