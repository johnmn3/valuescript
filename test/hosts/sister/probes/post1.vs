(ns post1.main
  "VS in the primary seat posts one request to the TeaVM sister's inbox over the cohost.bodies mailbox (eve disk atoms,
   vs.eve-disk) and prints what the inbox holds. Run under vs-eve-host with SISTER_ROOT (a host path under --eve-root)."
  (:require [cohost.bodies :as b]
            [vs.eve-disk :as ed]))

(let [root (System/getenv "SISTER_ROOT")
      mb (b/mailbox-atoms root "mb" [:vs :teavm])
      t (b/call-async mb :vs :teavm {:var 'cohost.teavm-sister/invoke-member
                                     :args [{:op :static :class "java.lang.Long" :member "toBinaryString" :args [42]}]})]
  (println "POSTED" (pr-str t))
  (println "INBOX" (pr-str (ed/value (get-in mb [:inboxes :teavm]))))
  (println "REPLIES" (pr-str (ed/value (:replies mb)))))
