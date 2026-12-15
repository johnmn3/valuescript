;; vs-test-timeout: 120
;; gaps: TS-U7.7
(ns u7-cert-gate-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §3 step 6, amended 2026-12-15 after C's 2:25 PM ET ruling): which
   definitions a minting session infers a record certificate for. A lang namespace's definition: in every minting
   session, as before. A user namespace's unclaimed definition: only in a `certs` session (boot.vs re-arms inference
   with 2; only vs build eve-mint passes the word), never in vs run's compile or its harvest. A claimed definition: the
   certificate its claim was proved by, everywhere, with no inference of its own. Red on a pair without the gate:
   vs.analyzer/cost-record-wanted? does not exist there."
  (:require [vs.analyzer :as an]
            [clojure.test :refer [deftest is]]))

(def claimed "cost v1 a claimed definition's certificate text")

(deftest a-program-compile-infers-no-unclaimed-user-definition
  (an/ty-arm! 1)   ;; every session's open (boot.vs ses_open)
  (is (false? (an/cost-record-wanted? true nil)) "a user namespace's unclaimed definition: no inference")
  (is (true? (an/cost-record-wanted? true claimed)) "a claimed definition keeps its proof")
  (is (true? (an/cost-record-wanted? false nil)) "a lang namespace's definition: as before")
  (an/ty-arm! false))

(deftest a-certs-session-infers-every-definition
  (an/ty-arm! 2)   ;; `certs` (boot.vs, after the word loop)
  (is (true? (an/cost-record-wanted? true nil)) "a user namespace's unclaimed definition: inferred")
  (is (true? (an/cost-record-wanted? true claimed)))
  (is (true? (an/cost-record-wanted? false nil)))
  (an/ty-arm! false)
  (is (false? (an/cost-record-wanted? true nil)) "arming again without `certs` clears it"))
