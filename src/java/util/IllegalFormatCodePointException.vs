(ns java.util.IllegalFormatCodePointException
  "java.util.IllegalFormatCodePointException — a code point %c cannot render: \"Code point = %#x\" (UP1 A6c; A6-CONTRACT.md §4). Thrown by clojure.core/format (packet C1): the instance
   {:vs-type \"java.util.IllegalFormatCodePointException\" :message <the JDK's getMessage text> :cause nil} plus its fields, so (ex-message e) and the
   getters answer as the JDK's do." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -hex
  "Integer.toHexString of a 32-bit int"
  [n]
  (let [u (if (neg? n) (+ n 4294967296) n)]
    (if (= u 0)
      "0"
      (loop [u u out ""]
        (if (= u 0) out (recur (quot u 16) (str (subs "0123456789abcdef" (mod u 16) (+ (mod u 16) 1)) out)))))))

(defn -new
  "the exception, its message computed as the JDK's getMessage computes it"
  [c]
  (merge (i/throwable "java.util.IllegalFormatCodePointException" (str "Code point = 0x" (-hex c)) nil) {:codePoint c}))

(i/register-class! "java.util.IllegalFormatCodePointException"
  {:super "java.util.IllegalFormatException"
   :interfaces []
   :ctor (fn [c] (-new c))
   :methods {"getCodePoint" (fn [this] (get this :codePoint))}})
