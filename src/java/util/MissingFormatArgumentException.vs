(ns java.util.MissingFormatArgumentException
  "java.util.MissingFormatArgumentException — a specifier with no argument left: \"Format specifier '%s'\" (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.MissingFormatArgumentException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [s]
  (merge (i/throwable "java.util.MissingFormatArgumentException" (str "Format specifier '" s "'") nil) {:formatSpecifier s}))

(i/register-class! "java.util.MissingFormatArgumentException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [s] (-new s))
   :methods {"getFormatSpecifier" (fn [this] (get this :formatSpecifier))}})
