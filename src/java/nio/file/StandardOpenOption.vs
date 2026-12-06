(ns java.nio.file.StandardOpenOption
  "java.nio.file.StandardOpenOption — an enum of the java.nio.file options (UP1 A6b): each constant an instance
   {:vs-type \"java.nio.file.StandardOpenOption\" :name \"<NAME>\"}; name, toString and ordinal answer it." {:vs/lang true}
  (:require [vs.interop :as i]))

(def READ {:vs-type "java.nio.file.StandardOpenOption" :name "READ" :ordinal 0})
(def WRITE {:vs-type "java.nio.file.StandardOpenOption" :name "WRITE" :ordinal 1})
(def APPEND {:vs-type "java.nio.file.StandardOpenOption" :name "APPEND" :ordinal 2})
(def TRUNCATE_EXISTING {:vs-type "java.nio.file.StandardOpenOption" :name "TRUNCATE_EXISTING" :ordinal 3})
(def CREATE {:vs-type "java.nio.file.StandardOpenOption" :name "CREATE" :ordinal 4})
(def CREATE_NEW {:vs-type "java.nio.file.StandardOpenOption" :name "CREATE_NEW" :ordinal 5})
(def DELETE_ON_CLOSE {:vs-type "java.nio.file.StandardOpenOption" :name "DELETE_ON_CLOSE" :ordinal 6})
(def SPARSE {:vs-type "java.nio.file.StandardOpenOption" :name "SPARSE" :ordinal 7})
(def SYNC {:vs-type "java.nio.file.StandardOpenOption" :name "SYNC" :ordinal 8})
(def DSYNC {:vs-type "java.nio.file.StandardOpenOption" :name "DSYNC" :ordinal 9})

(defn values [] [READ WRITE APPEND TRUNCATE_EXISTING CREATE CREATE_NEW DELETE_ON_CLOSE SPARSE SYNC DSYNC])

(i/register-class! "java.nio.file.StandardOpenOption"
  {:super "java.lang.Enum" :interfaces ["java.nio.file.OpenOption"]
   :methods {"name"     (fn [this] (get this :name))
             "toString" (fn [this] (get this :name))
             "ordinal"  (fn [this] (get this :ordinal))}})
