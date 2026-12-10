(ns java.time.temporal.ChronoUnit
  "java.time.temporal.ChronoUnit — the enum's constants (K6: ring.middleware.cookies reads SECONDS)." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.time.temporal.ChronoUnit"
  {:super "java.lang.Enum" :interfaces ["java.time.temporal.TemporalUnit"]
   :methods {"name" (fn [this] (get this :name)) "toString" (fn [this] (get this :name))}})

(defn- -unit [nm] (i/new-object "java.time.temporal.ChronoUnit" {:name nm}))
(def NANOS (-unit "NANOS")) (def MICROS (-unit "MICROS")) (def MILLIS (-unit "MILLIS")) (def SECONDS (-unit "SECONDS"))
(def MINUTES (-unit "MINUTES")) (def HOURS (-unit "HOURS")) (def DAYS (-unit "DAYS")) (def WEEKS (-unit "WEEKS"))
(def MONTHS (-unit "MONTHS")) (def YEARS (-unit "YEARS"))
