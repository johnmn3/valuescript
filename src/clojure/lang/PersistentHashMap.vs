(ns clojure.lang.PersistentHashMap
  "clojure.lang.PersistentHashMap — the class of a ValueScript map of more than 8 entries
   (vs.interop/class-name-of), with Clojure 1.12's supers (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md). Its methods are clojure.lang.APersistentMap's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentArrayMap :as am]))

(def EMPTY {})

(defn create
  "PersistentHashMap.create(kvs…)"
  ([kvs] (if (map? kvs) kvs (apply hash-map kvs)))
  ([k v] {k v}))

(defn createWithCheck [kvs] (am/createWithCheck kvs))

(i/register-class! "clojure.lang.PersistentHashMap"
  {:super "clojure.lang.APersistentMap"
   :interfaces ["clojure.lang.IEditableCollection" "clojure.lang.IObj" "clojure.lang.IMapIterable" "clojure.lang.IKVReduce"]})
