(ns clojure.lang.Util
  "clojure.lang.Util — Clojure's hashing and equality statics (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): hashCombine, hasheq (clojure.lang.Murmur3's core), hash (Java's
   hashCode of ValueScript's own values), equiv, equals. The hashCode / hasheq methods of the clojure.lang value
   classes are registered here, so a program that asks a value for its hash loads this file and one that only
   counts a vector does not." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]
            [java.lang.Object :as o]
            [java.lang.Double :as d]
            [clojure.lang.Murmur3 :as m]
            [clojure.lang.PersistentVector]
            [clojure.lang.PersistentArrayMap]
            [clojure.lang.PersistentHashMap]
            [clojure.lang.PersistentHashSet]
            [clojure.lang.PersistentList]
            [clojure.lang.LazySeq]))

(defn hashCombine [seed h] (m/hash-combine seed h))

(defn hasheq [x] (m/hasheq* x))

(defn java-hash
  "Util.hash: Java's hashCode of x (0 for nil) — a List's 31-fold, a Map's sum of key ^ value, a Set's sum"
  [x]
  (cond (nil? x) 0
        (string? x) (o/string-hash x)
        (boolean? x) (if x 1231 1237)
        (number? x) (if (and (integer? x) (not (m/float-box? x)))
                      (let [[hi lo] (n/split64 x)] (bit-xor hi (m/int32 lo)))
                      (d/hashCode x))
        (keyword? x) (m/hasheq* x)
        (symbol? x) (m/hash-combine (o/string-hash (name x)) (if (nil? (namespace x)) 0 (o/string-hash (namespace x))))
        (map? x) (if (some? (get x :vs-type))
                   (i/invoke x "hashCode")
                   (reduce (fn [h e] (m/int32 (+ h (bit-xor (java-hash (first e)) (java-hash (second e)))))) 0 x))
        (set? x) (reduce (fn [h e] (m/int32 (+ h (java-hash e)))) 0 x)
        (or (vector? x) (seq? x) (list? x)) (reduce (fn [h e] (m/int32 (+ (m/imul 31 h) (java-hash e)))) 1 x)
        :else (i/invoke x "hashCode")))

(defn equiv [a b] (= a b))
(defn equals [a b] (if (nil? a) (nil? b) (= a b)))
(defn identical [a b] (identical? a b))

(i/register-class! "clojure.lang.Util" {:super "java.lang.Object" :interfaces []})

(def value-hash-methods
  {"hashCode" (fn [this] (java-hash this))
   "hasheq"   (fn [this] (m/hasheq* this))})

(i/register-class! "clojure.lang.APersistentVector" {:methods value-hash-methods})
(i/register-class! "clojure.lang.APersistentMap" {:methods value-hash-methods})
(i/register-class! "clojure.lang.APersistentSet" {:methods value-hash-methods})
(i/register-class! "clojure.lang.ASeq" {:methods value-hash-methods})
(i/register-class! "clojure.lang.LazySeq" {:methods value-hash-methods})
(i/register-class! "clojure.lang.Keyword" {:methods value-hash-methods})
(i/register-class! "clojure.lang.Symbol" {:methods value-hash-methods})
