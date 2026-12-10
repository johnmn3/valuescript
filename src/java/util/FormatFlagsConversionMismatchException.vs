(ns java.util.FormatFlagsConversionMismatchException
  "java.util.FormatFlagsConversionMismatchException — a flag the conversion does not take: \"Conversion = c, Flags = f\" (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.FormatFlagsConversionMismatchException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [f c]
  (merge (i/throwable "java.util.FormatFlagsConversionMismatchException" (str "Conversion = " c ", Flags = " f) nil) {:flags f :conversion c}))

(i/register-class! "java.util.FormatFlagsConversionMismatchException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [f c] (-new f c))
   :methods {"getFlags" (fn [this] (get this :flags))
             "getConversion" (fn [this] (get this :conversion))}})
