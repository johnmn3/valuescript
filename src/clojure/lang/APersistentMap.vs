(ns clojure.lang.APersistentMap
  "clojure.lang.APersistentMap — the clojure.lang and java.util.Map methods of a ValueScript map (UP1 A6a;
   contract test/up1-conformance/A6-CONTRACT.md), registered on the abstract superclass both map classes extend:
   count, size, valAt, get, containsKey, containsValue, entryAt, assoc, without, cons, seq, keySet, values,
   entrySet, isEmpty, iterator, meta / withMeta, toString, equiv. hashCode / hasheq are clojure.lang.Util's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentArrayMap]
            [clojure.lang.PersistentHashMap]
            [clojure.lang.AFn]
            [clojure.lang.SeqIterator :as it]))

(i/register-class! "clojure.lang.APersistentMap"
  {:methods {"count"         (fn [this] (count this))
             "size"          (fn [this] (count this))
             "isEmpty"       (fn [this] (= 0 (count this)))
             "valAt"         (fn ([this k] (get this k)) ([this k nf] (get this k nf)))
             "get"           (fn [this k] (get this k))
             "getOrDefault"  (fn [this k nf] (get this k nf))
             "containsKey"   (fn [this k] (contains? this k))
             "containsValue" (fn [this v] (some? (some (fn [e] (= (second e) v)) this)))
             "entryAt"       (fn [this k] (if (contains? this k) [k (get this k)] nil))
             "assoc"         (fn [this k v] (assoc this k v))
             "without"       (fn [this k] (dissoc this k))
             "cons"          (fn [this x] (conj this x))
             "seq"           (fn [this] (seq this))
             "empty"         (fn [this] (empty this))
             "keySet"        (fn [this] (set (keys this)))
             "values"        (fn [this] (vals this))
             "entrySet"      (fn [this] (set (map vec this)))
             "iterator"      (fn [this] (it/iterator-of this))
             "meta"          (fn [this] (meta this))
             "withMeta"      (fn [this m] (with-meta this m))
             "equiv"         (fn [this o] (= this o))
             "equals"        (fn [this o] (= this o))
             "toString"      (fn [this] (pr-str this))}})
