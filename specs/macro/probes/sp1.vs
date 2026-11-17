(ns sp1.main (:require [sp1.lib :as l]))
;; run: VS_LIB_ROOTS=<this dir>/lib VS_SESSION_PRELUDE=whole (the library must reach the session); JVM Clojure 1.12.0: SP1 3 1 2 0
(defmacro m1 [] 1)
(println "SP1" (l/e1 1) (l/c3 "s") (l/e5 1) (+ (l/e3 1) (l/e4 1) (l/e2 1) -8))
