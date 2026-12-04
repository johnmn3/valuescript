(ns lpy1.main
  "VS in the primary seat makes one basilisp-only call — (python/hex 255), Python's own builtin, which no VS or JVM seat
   serves — answered by the basilisp body (src/hosts/lpy/body.lpy: basilisp 0.5.1 on CPython 3.13 for WASI, running eve's
   :lpy-wasi row) over the cohost.bodies mailbox: eve disk atoms in the shared domain, read and written by both seats as
   Eve values. Run under vs-eve-host with SISTER_ROOT (a host path under --eve-root); the body serves the same root.
   basilisp 0.5.1: (prn (python/hex 255)) => \"0xff\"."
  (:require [cohost.bodies :as b]))

(let [root (System/getenv "SISTER_ROOT")
      mb (b/mailbox-atoms root "mb" [:vs :lpy])
      t (b/call-async mb :vs :lpy {:form "(python/hex 255)"})]
  (println "VS-POSTED" (:id t))
  (println "VS-CALL" (pr-str (b/await mb t #(Thread/sleep 100) 6000))))
