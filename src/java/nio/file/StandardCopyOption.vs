(ns java.nio.file.StandardCopyOption
  "java.nio.file.StandardCopyOption — an enum of the java.nio.file options (UP1 A6b): each constant an instance
   {:vs-type \"java.nio.file.StandardCopyOption\" :name \"<NAME>\"}; name, toString and ordinal answer it." {:vs/lang true}
  (:require [vs.interop :as i]))

(def REPLACE_EXISTING {:vs-type "java.nio.file.StandardCopyOption" :name "REPLACE_EXISTING" :ordinal 0})
(def COPY_ATTRIBUTES {:vs-type "java.nio.file.StandardCopyOption" :name "COPY_ATTRIBUTES" :ordinal 1})
(def ATOMIC_MOVE {:vs-type "java.nio.file.StandardCopyOption" :name "ATOMIC_MOVE" :ordinal 2})

(defn values [] [REPLACE_EXISTING COPY_ATTRIBUTES ATOMIC_MOVE])

(i/register-class! "java.nio.file.StandardCopyOption"
  {:super "java.lang.Enum" :interfaces ["java.nio.file.CopyOption"]
   :methods {"name"     (fn [this] (get this :name))
             "toString" (fn [this] (get this :name))
             "ordinal"  (fn [this] (get this :ordinal))}})
