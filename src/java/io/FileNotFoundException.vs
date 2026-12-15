(ns java.io.FileNotFoundException
  "java.io.FileNotFoundException — a file could not be opened: \"<path> (<reason>)\" (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]))

(i/register-class! "java.io.FileNotFoundException" {:super "java.io.IOException" :interfaces []})
