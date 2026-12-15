(ns java.io.UnsupportedEncodingException
  "java.io.UnsupportedEncodingException — a named character encoding is not supported; the message is the name (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]))

(i/register-class! "java.io.UnsupportedEncodingException" {:super "java.io.IOException" :interfaces []})
