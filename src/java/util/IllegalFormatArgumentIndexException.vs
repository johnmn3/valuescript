(ns java.util.IllegalFormatArgumentIndexException
  "java.util.IllegalFormatArgumentIndexException — an argument index below 1 or past an int: \"Illegal format argument index = %d\" (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.IllegalFormatArgumentIndexException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [index]
  (merge (i/throwable "java.util.IllegalFormatArgumentIndexException" (if (= index -2147483648) "Format argument index: (not representable as int)" (str "Illegal format argument index = " index)) nil) {:index index}))

(i/register-class! "java.util.IllegalFormatArgumentIndexException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [index] (-new index))
   :methods {"getIndex" (fn [this] (get this :index))}})
