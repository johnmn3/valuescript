(ns java.util.IllegalFormatFlagsException
  "java.util.IllegalFormatFlagsException — an illegal combination of flags: \"Flags = '%s'\" (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.IllegalFormatFlagsException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [f]
  (merge (i/throwable "java.util.IllegalFormatFlagsException" (str "Flags = '" f "'") nil) {:flags f}))

(i/register-class! "java.util.IllegalFormatFlagsException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [f] (-new f))
   :methods {"getFlags" (fn [this] (get this :flags))}})
