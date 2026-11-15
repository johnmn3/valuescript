(ns clojure.lang.APersistentVector
  "clojure.lang.APersistentVector — the clojure.lang and java.util.List methods of a ValueScript vector (UP1 A6a;
   contract test/up1-conformance/A6-CONTRACT.md), registered on the abstract superclass the vector's class
   extends: count, nth, valAt, get, containsKey, entryAt, assoc, cons, peek, pop, seq, rseq, size, isEmpty,
   contains, indexOf, subList, iterator, meta / withMeta, toString, equiv, compareTo; a map entry is a 2-vector,
   so getKey / getValue / key / val are here too. hashCode / hasheq are clojure.lang.Util's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentVector]
            [clojure.lang.AFn]
            [clojure.lang.SeqIterator :as it]))

(defn ioobe! [k n] (i/throw! "java.lang.IndexOutOfBoundsException" (str "Index " k " out of bounds for length " n)))

(defn nth*
  ([v k] (if (and (integer? k) (>= k 0) (< k (count v))) (nth v k) (ioobe! k (count v))))
  ([v k nf] (if (and (integer? k) (>= k 0) (< k (count v))) (nth v k) nf)))

(defn index-of* [v x] (loop [k 0] (cond (>= k (count v)) -1 (= (nth v k) x) k :else (recur (+ k 1)))))
(defn last-index-of* [v x] (loop [k (- (count v) 1)] (cond (< k 0) -1 (= (nth v k) x) k :else (recur (- k 1)))))

(defn compare-vectors
  "APersistentVector.compareTo: the shorter first, else the first unequal element's compare"
  [a b]
  (cond (< (count a) (count b)) -1
        (> (count a) (count b)) 1
        :else (loop [k 0]
                (if (>= k (count a))
                  0
                  (let [c (clojure.core/compare (nth a k) (nth b k))]
                    (if (= c 0) (recur (+ k 1)) c))))))

(i/register-class! "clojure.lang.APersistentVector"
  {:methods {"count"       (fn [this] (count this))
             "size"        (fn [this] (count this))
             "length"      (fn [this] (count this))
             "isEmpty"     (fn [this] (= 0 (count this)))
             "nth"         (fn ([this k] (nth* this k)) ([this k nf] (nth* this k nf)))
             "get"         (fn [this k] (nth* this k))
             "valAt"       (fn ([this k] (get this k)) ([this k nf] (get this k nf)))
             "containsKey" (fn [this k] (contains? this k))
             "entryAt"     (fn [this k] (if (contains? this k) [k (get this k)] nil))
             "assoc"       (fn [this k v] (assoc this k v))
             "assocN"      (fn [this k v] (assoc this k v))
             "cons"        (fn [this x] (conj this x))
             "peek"        (fn [this] (peek this))
             "pop"         (fn [this] (pop this))
             "seq"         (fn [this] (seq this))
             "rseq"        (fn [this] (rseq this))
             "empty"       (fn [this] (empty this))
             "contains"    (fn [this x] (>= (index-of* this x) 0))
             "indexOf"     (fn [this x] (index-of* this x))
             "lastIndexOf" (fn [this x] (last-index-of* this x))
             "subList"     (fn [this a b] (subvec this a b))
             "toArray"     (fn [this] (vec this))
             "iterator"    (fn [this] (it/iterator-of this))
             "meta"        (fn [this] (meta this))
             "withMeta"    (fn [this m] (with-meta this m))
             "equiv"       (fn [this o] (= this o))
             "equals"      (fn [this o] (= this o))
             "compareTo"   (fn [this o] (compare-vectors this o))
             "toString"    (fn [this] (pr-str this))
             "getKey"      (fn [this] (nth* this 0))
             "getValue"    (fn [this] (nth* this 1))
             "key"         (fn [this] (nth* this 0))
             "val"         (fn [this] (nth* this 1))}})
