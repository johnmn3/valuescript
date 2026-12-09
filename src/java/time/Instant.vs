(ns java.time.Instant
  "java.time.Instant — an instant as epoch milliseconds (K6: the factories Selmer and ring name). Labeled distance:
   java.time's arithmetic and zones are not carried." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.time.Instant"
  {:super "java.lang.Object" :interfaces ["java.lang.Comparable" "java.io.Serializable"]
   :methods {"toEpochMilli"   (fn [this] (get this :ms))
             "getEpochSecond" (fn [this] (quot (get this :ms) 1000))
             "toString"       (fn [this] (str (get this :ms)))}})

(defn ofEpochMilli [ms] (i/new-object "java.time.Instant" {:ms ms}))
(defn ofEpochSecond ([s] (ofEpochMilli (* s 1000))) ([s nanos] (ofEpochMilli (+ (* s 1000) (quot nanos 1000000)))))
