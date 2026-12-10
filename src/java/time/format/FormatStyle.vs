(ns java.time.format.FormatStyle
  "java.time.format.FormatStyle — the enum's constants (K6: Selmer's date formats at load)." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.time.format.FormatStyle"
  {:super "java.lang.Enum" :interfaces []
   :methods {"name" (fn [this] (get this :name)) "toString" (fn [this] (get this :name)) "ordinal" (fn [this] (get this :ordinal))}})

(defn- -style [nm k] (i/new-object "java.time.format.FormatStyle" {:name nm :ordinal k}))
(def FULL (-style "FULL" 0))
(def LONG (-style "LONG" 1))
(def MEDIUM (-style "MEDIUM" 2))
(def SHORT (-style "SHORT" 3))
