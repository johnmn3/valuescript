(ns java.io.EOFException
  "java.io.EOFException — end of input reached unexpectedly (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]))

(i/register-class! "java.io.EOFException" {:super "java.io.IOException" :interfaces []})
