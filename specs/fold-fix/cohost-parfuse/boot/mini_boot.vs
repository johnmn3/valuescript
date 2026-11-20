;; boot.sh build's miniature: one cohost namespace with the REPL attached (cohost.policy; the 11-07 sweep compiled
;; cohost.scan in 25 s)
(ns ^:vs/repl cohost.vs-mini
  (:require [cohost.policy :as policy]))
(println "VS-COHOST-MINI: policy" (some? policy/host-overrides))
