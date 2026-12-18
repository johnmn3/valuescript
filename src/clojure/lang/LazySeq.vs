(ns clojure.lang.LazySeq
  "clojure.lang.LazySeq — the class of every ValueScript seq that is not a list (vs.interop/class-name-of), with
   Clojure 1.12's supers (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md). Its methods are the ISeq
   methods clojure.lang.ASeq's file registers on it." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.PersistentList]
            [clojure.lang.PersistentVector :as pv]))

(pv/interface! "clojure.lang.IPending" [])

(i/register-class! "clojure.lang.LazySeq"
  {:super "clojure.lang.Obj"
   :interfaces ["clojure.lang.ISeq" "clojure.lang.Sequential" "java.util.List" "clojure.lang.IPending" "clojure.lang.IHashEq"]})
