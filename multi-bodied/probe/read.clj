;; Phase-0 hosting probe, the third reader. Joins after both bodies
;; have closed; mints the program atom first (same order), reads and
;; digests without writing. Its digest must equal both bodies'
;; final digests.
(require '[cohost.atom-eve-file :as hosting]
         '[cohost.atom :as atom-layer])
(def dir (System/getenv "MB_DIR"))
(hosting/install! {:dir dir})
(def prog (atom-layer/make-atom {:step 0 :trail [] :by {}}))
(println "READER VALUE=" (pr-str (atom-layer/deref-atom prog)))
(println "READER DIGESTS=" (pr-str (hosting/root-digests prog)))
(hosting/close-hosting!)
(println "READER DONE")
