(ns clojure.lang.PersistentVector
  "clojure.lang.PersistentVector — the class of a ValueScript vector (vs.interop/class-name-of), with Clojure
   1.12's supers and the interfaces they extend, so instance? and the method lookup walk them (UP1 A6a;
   contract test/up1-conformance/A6-CONTRACT.md). Its methods are java.lang's / clojure.lang.APersistentVector's;
   a map entry is a 2-vector here (MapEntry's methods sit on this class too)." {:vs/lang true}
  (:require [vs.interop :as i]))

(def EMPTY [])

(defn create
  "PersistentVector.create(items): a vector of the items (a seq, a list, or several args)"
  ([items] (vec items))
  ([a b] [a b])
  ([a b c] [a b c]))

(defn adopt [items] (vec items))

(defn interface! [fqcn supers] (i/register-class! fqcn {:super nil :interfaces supers :interface true}))

(interface! "clojure.lang.Seqable" [])
(interface! "clojure.lang.IPersistentCollection" ["clojure.lang.Seqable"])
(interface! "clojure.lang.Counted" [])
(interface! "clojure.lang.ILookup" [])
(interface! "clojure.lang.Associative" ["clojure.lang.IPersistentCollection" "clojure.lang.ILookup"])
(interface! "clojure.lang.Sequential" [])
(interface! "clojure.lang.IPersistentStack" ["clojure.lang.IPersistentCollection"])
(interface! "clojure.lang.Reversible" [])
(interface! "clojure.lang.Indexed" ["clojure.lang.Counted"])
(interface! "clojure.lang.IPersistentVector" ["clojure.lang.Associative" "clojure.lang.Sequential" "clojure.lang.IPersistentStack"
                                              "clojure.lang.Reversible" "clojure.lang.Indexed"])
(interface! "clojure.lang.IMeta" [])
(interface! "clojure.lang.IObj" ["clojure.lang.IMeta"])
(interface! "clojure.lang.IFn" ["java.util.concurrent.Callable" "java.lang.Runnable"])
(interface! "clojure.lang.IHashEq" [])
(interface! "clojure.lang.IEditableCollection" [])
(interface! "clojure.lang.IReduceInit" [])
(interface! "clojure.lang.IReduce" ["clojure.lang.IReduceInit"])
(interface! "clojure.lang.IKVReduce" [])
(interface! "clojure.lang.IDrop" [])
(interface! "java.lang.Iterable" [])
(interface! "java.util.Collection" ["java.lang.Iterable"])
(interface! "java.util.List" ["java.util.Collection"])
(interface! "java.util.RandomAccess" [])

(i/register-class! "clojure.lang.AFn" {:super "java.lang.Object" :interfaces ["clojure.lang.IFn"]})
(i/register-class! "clojure.lang.APersistentVector"
  {:super "clojure.lang.AFn"
   :interfaces ["clojure.lang.IPersistentVector" "java.lang.Iterable" "java.util.List" "java.util.RandomAccess"
                "java.lang.Comparable" "java.io.Serializable" "clojure.lang.IHashEq"]})
(i/register-class! "clojure.lang.PersistentVector"
  {:super "clojure.lang.APersistentVector"
   :interfaces ["clojure.lang.IObj" "clojure.lang.IEditableCollection" "clojure.lang.IReduce" "clojure.lang.IKVReduce"
                "clojure.lang.IDrop"]})
