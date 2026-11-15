(ns java.net.UnknownHostException
  "java.net.UnknownHostException — a host name that could not be resolved (no network here) (UP1 A6b; test/up1-conformance/A6-CONTRACT.md). Throwable's constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]))

(i/register-class! "java.net.UnknownHostException" {:super "java.io.IOException" :interfaces []})
