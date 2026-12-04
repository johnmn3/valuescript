(ns call2.main
  "call1, in the one-thread binding: the TeaVM sister is instantiated INSIDE this program's process by its embedder
   (src/hosts/teavm-sister/vs_host.py) and runs only when this program's await pumps it (cohost.bodies/pump!, doorbell op
   14). One JVM-only call — java.lang.Long/toBinaryString 42 — answered over the cohost.bodies mailbox in the shared eve
   domain. JVM Clojure 1.12.0: (Long/toBinaryString 42) => \"101010\"."
  (:require [cohost.bodies :as b]))

(let [root (System/getenv "SISTER_ROOT")
      mb (b/mailbox-atoms root "mb" [:vs :teavm])
      t (b/call-async mb :vs :teavm {:var 'cohost.teavm-sister/invoke-member
                                     :args [{:op :static :class "java.lang.Long" :member "toBinaryString"
                                             :args [42]}]})]
  (println "VS-POSTED" (:id t))
  (println "VS-CALL" (pr-str (b/await mb t b/pump! 40))))
