;; Phase-0 hosting probe, body B (the server). Installs the
;; file-domain hosting over (System/getenv "MB_DIR"), mints the
;; shared program atom first (deterministic mint order — bank 2),
;; tags it :peer, then serves the mailbox until two requests are
;; answered, waiting at the end until the caller's tag is visible
;; so the final digest is taken at quiescence.
(require '[cohost.atom-eve-file :as hosting]
         '[cohost.atom :as atom-layer]
         '[cohost.bodies :as bodies])
(def dir (System/getenv "MB_DIR"))
(hosting/install! {:dir dir})
(def prog (atom-layer/make-atom {:step 0 :trail [] :by {}}))
(atom-layer/swap-atom! prog (fn [v] (-> v (update :step inc) (update :trail conj :peer) (assoc-in [:by :peer] 7))))
(def mb (bodies/mailbox-atoms dir [:jvm :peer]))
(def stop (atom false))
(def state (atom {:processed #{}}))
(def served
  (loop [n 0 polls 0]
    (let [n (+ n (bodies/serve-once! mb :peer state))]
      (if (or (>= n 2) (> polls 1200))
        n
        (do (Thread/sleep 100) (recur n (inc polls)))))))
(println "PEER SERVED=" served)
(loop [polls 0]
  (when (and (not (contains? (:by (atom-layer/deref-atom prog)) :jvm))
             (< polls 600))
    (Thread/sleep 100)
    (recur (inc polls))))
(println "PEER VALUE=" (pr-str (atom-layer/deref-atom prog)))
(println "PEER DIGESTS=" (pr-str (hosting/root-digests prog)))
(println "PEER STATE=" (pr-str (hosting/hosting-state)))
(hosting/close-hosting!)
(println "PEER DONE")
