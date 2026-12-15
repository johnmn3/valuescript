(ns java.util.IllegalFormatWidthException
  "java.util.IllegalFormatWidthException — a width the conversion does not take: the width as the message (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.IllegalFormatWidthException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [w]
  (merge (i/throwable "java.util.IllegalFormatWidthException" (str w) nil) {:width w}))

(i/register-class! "java.util.IllegalFormatWidthException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [w] (-new w))
   :methods {"getWidth" (fn [this] (get this :width))}})
