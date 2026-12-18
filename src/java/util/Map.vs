(ns java.util.Map
  "java.util.Map — the interface and its statics (UP1 A6c; A6-CONTRACT.md §4). Map/of, Map/ofEntries and Map/copyOf
   answer the JDK's unmodifiable map as ValueScript's own immutable map, refusing nil keys or values
   (NullPointerException) and a duplicate key (IllegalArgumentException \"duplicate key: k\") as the JDK's does;
   Map/entry is the [k v] map entry. The mutable maps are java.util.HashMap and its family." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]
            [java.util.AbstractMap :as am]))

(defn -map-of [kvs]
  (reduce (fn [m kv]
            (let [k (first kv) v (second kv)]
              (cond (or (nil? k) (nil? v)) (i/throw! "java.lang.NullPointerException" nil)
                    (contains? m k) (i/throw! "java.lang.IllegalArgumentException" (str "duplicate key: " (ac/-java-str k)))
                    :else (assoc m k v))))
          {} kvs))

(defn of
  "Map/of: k1 v1 k2 v2 …"
  [& kvs]
  (when (odd? (count kvs)) (i/throw! "java.lang.IllegalArgumentException" "Map/of takes key-value pairs"))
  (-map-of (partition 2 kvs)))

(defn ofEntries
  "Map/ofEntries: the entries ([k v]) given (one collection argument is its entries)"
  [& es]
  (-map-of (if (and (= 1 (count es)) (not (map? (first es))) (seq? (seq (first es))) (vector? (first (first es))))
             (first es)
             es)))

(defn entry
  "Map/entry: the unmodifiable entry [k v]"
  [k v]
  (when (or (nil? k) (nil? v)) (i/throw! "java.lang.NullPointerException" nil))
  [k v])

(defn copyOf
  "Map/copyOf: the map's entries as an unmodifiable map"
  [m]
  (let [es (am/-as-entries m)]
    (when (nil? es) (i/throw! "java.lang.NullPointerException" nil))
    (-map-of es)))

(i/register-class! "java.util.Map"
  {:super nil
   :interfaces []})
