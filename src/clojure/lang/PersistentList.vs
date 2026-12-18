(ns clojure.lang.PersistentList
  "clojure.lang.PersistentList — the class of a ValueScript list (vs.interop/class-name-of), with Clojure
   1.12's supers (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md). Its methods are clojure.lang.ASeq's." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentVector :as pv]))

(def EMPTY (list))

(defn create [items] (apply list items))

(pv/interface! "clojure.lang.ISeq" ["clojure.lang.IPersistentCollection"])
(pv/interface! "clojure.lang.IPersistentList" ["clojure.lang.Sequential" "clojure.lang.IPersistentStack"])

(i/register-class! "clojure.lang.Obj" {:super "java.lang.Object" :interfaces ["clojure.lang.IObj" "java.io.Serializable"]})
(i/register-class! "clojure.lang.ASeq"
  {:super "clojure.lang.Obj"
   :interfaces ["clojure.lang.ISeq" "clojure.lang.Sequential" "java.util.List" "java.io.Serializable" "clojure.lang.IHashEq"]})
(i/register-class! "clojure.lang.PersistentList"
  {:super "clojure.lang.ASeq"
   :interfaces ["clojure.lang.IPersistentList" "clojure.lang.IReduce" "java.util.List" "clojure.lang.Counted"]})
