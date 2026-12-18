(ns java.nio.charset.IllegalCharsetNameException
  "java.nio.charset.IllegalCharsetNameException — a charset name that is not legal; the message is the name (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.nio.charset.IllegalCharsetNameException" {:super "java.lang.IllegalArgumentException" :interfaces []})
