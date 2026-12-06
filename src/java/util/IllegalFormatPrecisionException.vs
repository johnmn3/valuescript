(ns java.util.IllegalFormatPrecisionException
  "java.util.IllegalFormatPrecisionException — a precision the conversion does not take: the precision as the message (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.IllegalFormatPrecisionException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [p]
  (merge (i/throwable "java.util.IllegalFormatPrecisionException" (str p) nil) {:precision p}))

(i/register-class! "java.util.IllegalFormatPrecisionException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [p] (-new p))
   :methods {"getPrecision" (fn [this] (get this :precision))}})
