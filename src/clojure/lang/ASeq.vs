(ns clojure.lang.ASeq
  "clojure.lang.ASeq — the clojure.lang.ISeq and java.util.List methods of a ValueScript seq (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): first, next, more, seq, cons, count, size, isEmpty, get, contains,
   indexOf, iterator, peek / pop (a list is a stack), meta / withMeta, toString, equiv — registered on ASeq (a
   list's superclass), on clojure.lang.LazySeq (every other seq) and on clojure.lang.PersistentList$EmptyList (the
   empty list's class). hashCode / hasheq are clojure.lang.Util's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentList]
            [clojure.lang.LazySeq]
            [clojure.lang.SeqIterator :as it]))

(defn nth-seq
  [s k]
  (let [n (count s)]
    (if (and (integer? k) (>= k 0) (< k n))
      (nth s k)
      (i/throw! "java.lang.IndexOutOfBoundsException" (str "Index " k " out of bounds for length " n)))))

(def seq-methods
  {"first"    (fn [this] (first this))
   "next"     (fn [this] (next this))
   "more"     (fn [this] (rest this))
   "seq"      (fn [this] (seq this))
   "cons"     (fn [this x] (cons x this))
   "count"    (fn [this] (count this))
   "size"     (fn [this] (count this))
   "isEmpty"  (fn [this] (nil? (seq this)))
   "get"      (fn [this k] (nth-seq this k))
   "contains" (fn [this x] (some? (some (fn [e] (= e x)) this)))
   "indexOf"  (fn [this x] (loop [s (seq this) k 0] (cond (nil? s) -1 (= (first s) x) k :else (recur (next s) (+ k 1)))))
   "iterator" (fn [this] (it/iterator-of this))
   "toArray"  (fn [this] (vec this))
   "peek"     (fn [this] (first this))
   "pop"      (fn [this] (rest this))
   "empty"    (fn [this] (list))
   "meta"     (fn [this] (meta this))
   "withMeta" (fn [this m] (with-meta this m))
   "equiv"    (fn [this o] (= this o))
   "equals"   (fn [this o] (= this o))
   "toString" (fn [this] (pr-str this))})

(i/register-class! "clojure.lang.ASeq" {:methods seq-methods})
(i/register-class! "clojure.lang.LazySeq" {:methods (assoc seq-methods "isRealized" (fn [this] true))})
;; the empty list is its own class, outside ASeq (vs.interop's builtin: clojure.lang.PersistentList$EmptyList extends
;; clojure.lang.Obj): the same methods, and its pop refuses as Clojure's does
(i/register-class! "clojure.lang.PersistentList$EmptyList"
  {:methods (assoc seq-methods "pop" (fn [this] (i/throw! "java.lang.IllegalStateException" "Can't pop empty list")))})
