(ns java.nio.charset.MalformedInputException
  "java.nio.charset.MalformedInputException — input not legal in its charset (UP1 A6b): constructed with the
   malformed input's length; the message is the JDK's `Input length = <n>`." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.charset.CharacterCodingException]))

(i/register-class! "java.nio.charset.MalformedInputException"
  {:super "java.nio.charset.CharacterCodingException" :interfaces []
   :ctor (fn [n] (assoc (i/throwable "java.nio.charset.MalformedInputException" (str "Input length = " n)) :length n))
   :methods {"getInputLength" (fn [this] (get this :length))}})
