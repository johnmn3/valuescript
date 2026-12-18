(ns java.nio.charset.UnsupportedCharsetException
  "java.nio.charset.UnsupportedCharsetException — no support for a named charset; the message is the name (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.nio.charset.UnsupportedCharsetException" {:super "java.lang.IllegalArgumentException" :interfaces []})
