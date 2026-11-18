(ns clojure.lang.MapEntry
  "clojure.lang.MapEntry — a map entry (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md). A ValueScript map
   entry is a 2-vector marked an entry (vs.core/rt-map-entry; vs.interop/class-name-of reads it as
   clojure.lang.MapEntry), so (MapEntry. k v) and MapEntry/create build one, and getKey / getValue / key / val sit on
   clojure.lang.APersistentVector. A plain [k v] is no entry since UP1 unit 12: key / val refuse it, as the JVM does." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.APersistentVector]))

(defn create [k v] (vs.core/rt-map-entry k v))

(i/register-class! "clojure.lang.AMapEntry"
  {:super "clojure.lang.APersistentVector" :interfaces ["clojure.lang.IMapEntry"]})
(i/register-class! "clojure.lang.MapEntry"
  {:super "clojure.lang.AMapEntry"
   :interfaces []
   :ctor (fn [k v] (vs.core/rt-map-entry k v))})
