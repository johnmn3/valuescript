;; D7 (EVE-IN-LANDING-PLAN §4): the smallest program that expands eve's slab-type macro — eve/deftype
;; (eve.deftype-proto.macros). JVM Clojure with eve 0.9.3.2 on the classpath: D7 true
(ns d7.main (:require [eve.deftype-proto.macros :as eve]))
(eve/deftype P7 [^:int32 x ^:int32 y]
  clojure.lang.Counted
  (count [_] 2))
(println "D7" (some? P7))
