;; cohost on the VS kernel: the host adapter and the policy compiled in; cohost.rewrite, cohost.shim and cohost.boot
;; loaded at run time by the REPL this program carries (VS_REPL_PATH names the vendored cohost root).
(ns ^:vs/repl cohost.vs-boot
  (:require [cohost.hosts.vs]
            [cohost.adapter :as host]
            [cohost.policy :as policy]
            [vs.reader :as rdr]))
(println "VS-COHOST: host" (host/host-name) "core-ns" (host/core-ns-sym))
