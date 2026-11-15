(ns clojure.lang.PersistentArrayMap
  "clojure.lang.PersistentArrayMap — the class of a ValueScript map of 8 entries or fewer
   (vs.interop/class-name-of), with Clojure 1.12's supers (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md). Its methods are clojure.lang.APersistentMap's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentVector :as pv]))

(def EMPTY {})

(defn createWithCheck
  "PersistentArrayMap.createWithCheck(kvs): IllegalArgumentException on a duplicate key"
  [kvs]
  (let [kvs (vec kvs)]
    (loop [k 0 m {}]
      (if (>= k (count kvs))
        m
        (let [key (nth kvs k)]
          (if (contains? m key)
            (i/throw! "java.lang.IllegalArgumentException" (str "Duplicate key: " (pr-str key)))
            (recur (+ k 2) (assoc m key (nth kvs (+ k 1))))))))))

(pv/interface! "clojure.lang.IPersistentMap" ["java.lang.Iterable" "clojure.lang.Associative" "clojure.lang.Counted"])
(pv/interface! "java.util.Map" [])
(pv/interface! "clojure.lang.MapEquivalence" [])
(pv/interface! "clojure.lang.IMapIterable" [])

(i/register-class! "clojure.lang.APersistentMap"
  {:super "clojure.lang.AFn"
   :interfaces ["clojure.lang.IPersistentMap" "java.util.Map" "java.lang.Iterable" "java.io.Serializable"
                "clojure.lang.MapEquivalence" "clojure.lang.IHashEq"]})
(i/register-class! "clojure.lang.PersistentArrayMap"
  {:super "clojure.lang.APersistentMap"
   :interfaces ["clojure.lang.IObj" "clojure.lang.IEditableCollection" "clojure.lang.IMapIterable" "clojure.lang.IKVReduce"
                "clojure.lang.IDrop"]})
