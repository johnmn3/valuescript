(ns java.nio.file.LinkOption
  "java.nio.file.LinkOption — an enum of the java.nio.file options (UP1 A6b): each constant an instance
   {:vs-type \"java.nio.file.LinkOption\" :name \"<NAME>\"}; name, toString and ordinal answer it." {:vs/lang true}
  (:require [vs.interop :as i]))

(def NOFOLLOW_LINKS {:vs-type "java.nio.file.LinkOption" :name "NOFOLLOW_LINKS" :ordinal 0})

(defn values [] [NOFOLLOW_LINKS])

(i/register-class! "java.nio.file.LinkOption"
  {:super "java.lang.Enum" :interfaces ["java.nio.file.OpenOption"]
   :methods {"name"     (fn [this] (get this :name))
             "toString" (fn [this] (get this :name))
             "ordinal"  (fn [this] (get this :ordinal))}})
