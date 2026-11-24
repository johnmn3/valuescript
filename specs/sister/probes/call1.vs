(ns call1.main
  "VS in the primary seat makes one JVM-only call — java.lang.Long/toBinaryString 42, a static member VS's own shims do
   not serve — answered by the TeaVM sister over the cohost.bodies mailbox (eve disk atoms in the shared domain,
   vs.eve-disk). The request is the sister's invoke-member descriptor (Phase 3, S3 §4) addressed to its service var.
   Run under vs-eve-host with SISTER_ROOT (a host path under --eve-root); the sister serves the same root.
   JVM Clojure 1.12.0: (Long/toBinaryString 42) => \"101010\"."
  (:require [cohost.bodies :as b]))

(let [root (System/getenv "SISTER_ROOT")
      mb (b/mailbox-atoms root "mb" [:vs :teavm])
      t (b/call-async mb :vs :teavm {:var 'cohost.teavm-sister/invoke-member
                                     :args [{:op :static :class "java.lang.Long" :member "toBinaryString"
                                             :args [42]}]})]
  (println "VS-POSTED" (:id t))
  (println "VS-CALL" (pr-str (b/await mb t #(Thread/sleep 50) 2400))))
