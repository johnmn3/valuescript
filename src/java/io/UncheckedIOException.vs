(ns java.io.UncheckedIOException
  "java.io.UncheckedIOException — an IOException wrapped as unchecked (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.io.UncheckedIOException" {:super "java.lang.RuntimeException" :interfaces []})
