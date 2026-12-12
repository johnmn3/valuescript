(ns java.util.concurrent.TimeUnit
  "java.util.concurrent.TimeUnit — the JDK enum (UP1 A6c; A6-CONTRACT.md §4). A constant is the value
   {:vs-type \"java.util.concurrent.TimeUnit\" :name \"SECONDS\" :ordinal 3 :nanos 1000000000}: constants compare
   equal by value, as an enum compares by identity. Conversions truncate toward zero and saturate at Long's range,
   as the JDK's do, over longs (the bound taken before the multiply, as the JDK's cvt; until unit N the conversion
   ran over doubles and a result past 2^53 was the nearest double).
   sleep waits through the Thread/sleep program-runtime arm."
  (:require [vs.interop :as i]
            [Thread :as arm]))

(defn -unit [nm ordinal nanos]
  (i/new-object "java.util.concurrent.TimeUnit" {:name nm :ordinal ordinal :nanos nanos}))

(def NANOSECONDS (-unit "NANOSECONDS" 0 1))
(def MICROSECONDS (-unit "MICROSECONDS" 1 1000))
(def MILLISECONDS (-unit "MILLISECONDS" 2 1000000))
(def SECONDS (-unit "SECONDS" 3 1000000000))
(def MINUTES (-unit "MINUTES" 4 60000000000))
(def HOURS (-unit "HOURS" 5 3600000000000))
(def DAYS (-unit "DAYS" 6 86400000000000))

(def -all [NANOSECONDS MICROSECONDS MILLISECONDS SECONDS MINUTES HOURS DAYS])

(defn values
  "TimeUnit/values"
  []
  -all)

(defn valueOf
  "TimeUnit/valueOf: the constant of that name, else IllegalArgumentException as Enum.valueOf raises it"
  [nm]
  (or (first (filter (fn [u] (= (get u :name) nm)) -all))
      (i/throw! "java.lang.IllegalArgumentException" (str "No enum constant java.util.concurrent.TimeUnit." nm))))

;; Long's range exactly (UP1 A2 slice 6: vs.core/rt-lng-bits, as java.lang.Long's constants — a bare
;; 9223372036854775807 here is the double 2^63; MEASURED on chain s6: (.toNanos TimeUnit/DAYS 200000) answered
;; 9223372036854776000)
(def -long-max (vs.core/rt-lng-bits 2147483647 -1))
(def -long-min (vs.core/rt-lng-bits -2147483648 0))

(defn -convert
  "d units of `from` (nanos per unit) in units of `to`: an exact multiple when to is finer, a quotient truncated
   toward zero when coarser; saturated at Long's range"
  [d from to]
  (if (>= from to)
    ;; the JDK's cvt: the bound is taken before the multiply, which wraps on a long (unit N)
    (let [m (quot from to) mx (quot -long-max m)]
      (cond (> d mx) -long-max (< d (- mx)) -long-min :else (* d m)))
    (quot d (quot to from))))

(defn -nanos [u] (get u :nanos))

(i/register-class! "java.util.concurrent.TimeUnit"
  {:super "java.lang.Enum"
   :interfaces ["java.lang.Comparable" "java.io.Serializable"]
   :methods
   {"toNanos"   (fn [this d] (-convert d (-nanos this) 1))
    "toMicros"  (fn [this d] (-convert d (-nanos this) 1000))
    "toMillis"  (fn [this d] (-convert d (-nanos this) 1000000))
    "toSeconds" (fn [this d] (-convert d (-nanos this) 1000000000))
    "toMinutes" (fn [this d] (-convert d (-nanos this) 60000000000))
    "toHours"   (fn [this d] (-convert d (-nanos this) 3600000000000))
    "toDays"    (fn [this d] (-convert d (-nanos this) 86400000000000))
    "convert"   (fn [this d unit] (-convert d (-nanos unit) (-nanos this)))
    "sleep"     (fn [this d] (when (> d 0) (arm/sleep (-convert d (-nanos this) 1000000))) nil)
    "name"      (fn [this] (get this :name))
    "ordinal"   (fn [this] (get this :ordinal))
    "toString"  (fn [this] (get this :name))
    "compareTo" (fn [this o] (- (get this :ordinal) (get o :ordinal)))
    "equals"    (fn [this o] (= this o))
    "hashCode"  (fn [this] (hash (get this :name)))}})
