(ns java.io.IOException
  "java.io.IOException — an I/O operation failed or was interrupted (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.io.IOException" {:super "java.lang.Exception" :interfaces []})
