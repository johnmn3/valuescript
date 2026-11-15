(ns clojure.lang.PersistentHashSet
  "clojure.lang.PersistentHashSet — the class of a ValueScript set (vs.interop/class-name-of), with Clojure 1.12's
   supers (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md). Its methods are
   clojure.lang.APersistentSet's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentVector :as pv]))

(def EMPTY #{})

(defn create [items] (set items))

(defn createWithCheck
  "PersistentHashSet.createWithCheck(items): IllegalArgumentException on a duplicate"
  [items]
  (reduce (fn [s x]
            (if (contains? s x)
              (i/throw! "java.lang.IllegalArgumentException" (str "Duplicate key: " (pr-str x)))
              (conj s x)))
          #{} items))

(pv/interface! "clojure.lang.IPersistentSet" ["clojure.lang.IPersistentCollection" "clojure.lang.Counted"])
(pv/interface! "java.util.Set" ["java.util.Collection"])

(i/register-class! "clojure.lang.APersistentSet"
  {:super "clojure.lang.AFn"
   :interfaces ["clojure.lang.IPersistentSet" "java.util.Collection" "java.util.Set" "java.io.Serializable"
                "clojure.lang.IHashEq"]})
(i/register-class! "clojure.lang.PersistentHashSet"
  {:super "clojure.lang.APersistentSet"
   :interfaces ["clojure.lang.IObj" "clojure.lang.IEditableCollection"]})
