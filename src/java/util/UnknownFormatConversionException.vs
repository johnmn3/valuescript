(ns java.util.UnknownFormatConversionException
  "java.util.UnknownFormatConversionException — an unknown conversion: \"Conversion = '%s'\" (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.UnknownFormatConversionException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [s]
  (merge (i/throwable "java.util.UnknownFormatConversionException" (str "Conversion = '" s "'") nil) {:conversion s}))

(i/register-class! "java.util.UnknownFormatConversionException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [s] (-new s))
   :methods {"getConversion" (fn [this] (get this :conversion))}})
