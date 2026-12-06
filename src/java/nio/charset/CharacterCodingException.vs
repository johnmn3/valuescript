(ns java.nio.charset.CharacterCodingException
  "java.nio.charset.CharacterCodingException — a character encoding or decoding error (UP1 A6b)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]))

(i/register-class! "java.nio.charset.CharacterCodingException" {:super "java.io.IOException" :interfaces []})
