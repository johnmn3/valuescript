(ns java.util.IllegalFormatConversionException
  "java.util.IllegalFormatConversionException — the conversion c refused an argument of class arg: \"%c != %s\" (c, arg.getName()) (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.IllegalFormatConversionException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [c arg]
  (merge (i/throwable "java.util.IllegalFormatConversionException" (str c " != " (if (i/class?* arg) (get arg :name) (str arg))) nil) {:conversion c :argumentClass arg}))

(i/register-class! "java.util.IllegalFormatConversionException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [c arg] (-new c arg))
   :methods {"getConversion" (fn [this] (get this :conversion))
             "getArgumentClass" (fn [this] (get this :argumentClass))}})
