(ns java.net.MalformedURLException
  "java.net.MalformedURLException — a malformed URL or an unknown protocol (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]))

(i/register-class! "java.net.MalformedURLException" {:super "java.io.IOException" :interfaces []})
