;; Phase-0 hosting probe, body A (the caller). Same deterministic
;; mint order as the server: program atom first, then the mailbox.
;; Tags the program atom :jvm, digests it, then round-trips two
;; cohost.bodies calls to the :peer body and prints every result.
(require '[cohost.atom-eve-file :as hosting]
         '[cohost.atom :as atom-layer]
         '[cohost.bodies :as bodies])
(def dir (System/getenv "MB_DIR"))
(hosting/install! {:dir dir})
(def prog (atom-layer/make-atom {:step 0 :trail [] :by {}}))
(println "JVM VALUE-BEFORE=" (pr-str (atom-layer/deref-atom prog)))
(println "JVM DIGESTS-BEFORE=" (pr-str (hosting/root-digests prog)))
(atom-layer/swap-atom! prog (fn [v] (-> v (update :step inc) (update :trail conj :jvm) (assoc-in [:by :jvm] 42))))
(def mb (bodies/mailbox-atoms dir [:jvm :peer]))
(def sleep (fn [ms] (Thread/sleep ms)))
(def r1 (bodies/call mb :jvm :peer "(+ 40 2)" {:sleep sleep :timeout-ms 90000}))
(println "JVM CALL1=" (pr-str r1))
(def r2 (bodies/call mb :jvm :peer "{:doubled (* 2 21) :from-peer (+ 1 2 3)}" {:sleep sleep :timeout-ms 90000}))
(println "JVM CALL2=" (pr-str r2))
(loop [polls 0]
  (when (and (not (contains? (:by (atom-layer/deref-atom prog)) :peer))
             (< polls 600))
    (Thread/sleep 100)
    (recur (inc polls))))
(println "JVM VALUE-FINAL=" (pr-str (atom-layer/deref-atom prog)))
(println "JVM DIGESTS-FINAL=" (pr-str (hosting/root-digests prog)))
(println "JVM STATE=" (pr-str (hosting/hosting-state)))
(hosting/close-hosting!)
(println "JVM DONE")
