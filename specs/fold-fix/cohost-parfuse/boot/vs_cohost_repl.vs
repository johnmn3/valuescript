;; vs-cohost boot program. Compiled: the VS host adapter (cohost.hosts.vs, which
;; brings cohost.adapter and cohost.scan) and cohost.policy — the cohost
;; namespaces main's emitter accepts today. Loaded through the session at run
;; time (the REPL this program carries; VS_REPL_PATH names cohost's src):
;; cohost.rewrite, cohost.shim, cohost.boot — the emitter gaps on a loop
;; holding a closure and a nested let (docs/vs-cohost/STATUS.md, the emitter
;; defect), which those three files have and the session's evaluator does not
;; need. Run with VS_REPL_ATTACH=1 and feed docs/vs-cohost/boot/*.repl on stdin.
(ns ^:vs/repl cohost.vs-boot
  (:require [cohost.hosts.vs]
            [cohost.adapter :as host]
            [cohost.policy :as policy]
            [cohost.rewrite :as rw]
            [cohost.shim :as shim]
            [cohost.boot :as boot]
            [vs.reader :as rdr]))

(println "VS-COHOST: host" (host/host-name) "core-ns" (host/core-ns-sym))
