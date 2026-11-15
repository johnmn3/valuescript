(ns clojure.lang.MapEntry
  "clojure.lang.MapEntry — a map entry (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md). A ValueScript map
   entry is a 2-vector (vs.interop/class-name-of reads it as a PersistentVector), so (MapEntry. k v) and
   MapEntry/create build [k v], and getKey / getValue / key / val sit on clojure.lang.APersistentVector." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.APersistentVector]))

(defn create [k v] [k v])

(i/register-class! "clojure.lang.AMapEntry"
  {:super "clojure.lang.APersistentVector" :interfaces ["clojure.lang.IMapEntry"]})
(i/register-class! "clojure.lang.MapEntry"
  {:super "clojure.lang.AMapEntry"
   :interfaces []
   :ctor (fn [k v] [k v])})
