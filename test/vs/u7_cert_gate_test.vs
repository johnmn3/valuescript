;; vs-test-timeout: 120
(ns u7-cert-gate-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §3 step 6, amended 2026-12-15 after C's 2:25 PM ET ruling): which
   definitions a minting session infers a record certificate for. A lang namespace's definition: in every minting
   session, as before. A user namespace's unclaimed definition: only in a `certs` session (boot.vs re-arms inference
   with 2; only vs build eve-mint passes the word), never in vs run's compile or its harvest. A claimed definition: the
   certificate its claim was proved by, everywhere, with no inference of its own. Red on a pair without the gate:
   vs.analyzer/cost-record-wanted? does not exist there. The matrix: ty-arm! 1 or 2 × claimed or unclaimed × a user or a
   lang namespace — eight cases, of which only (1, unclaimed, user) is false.

   Green on the probe pairs pmt4 (ts/unit-7 cc6e40182ee) and pmt5 (8b9dca7a614), 9 passed each (2026-12-16)."
  (:require [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [clojure.test :refer [deftest is]]))

(def claimed "cost v1 a claimed definition's certificate text")

(deftest a-program-compile-infers-no-unclaimed-user-definition
  (an/ty-arm! 1)   ;; every session's open (boot.vs ses_open)
  (is (false? (an/cost-record-wanted? true nil)) "a user namespace's unclaimed definition: no inference")
  (is (true? (an/cost-record-wanted? true claimed)) "a claimed definition keeps its proof")
  (is (true? (an/cost-record-wanted? false nil)) "a lang namespace's definition: as before")
  (is (true? (an/cost-record-wanted? false claimed)) "a lang namespace's claimed definition: its proof")
  (an/ty-arm! false))

(deftest a-certs-session-infers-every-definition
  (an/ty-arm! 2)   ;; `certs` (boot.vs, after the word loop)
  (is (true? (an/cost-record-wanted? true nil)) "a user namespace's unclaimed definition: inferred")
  (is (true? (an/cost-record-wanted? true claimed)))
  (is (true? (an/cost-record-wanted? false nil)))
  (is (true? (an/cost-record-wanted? false claimed)))
  (an/ty-arm! false)
  (is (false? (an/cost-record-wanted? true nil)) "arming again without `certs` clears it"))

(deftest a-lang-namespace-is-not-a-user-namespace
  (an/ty-arm! 1)
  (is (false? (an/cost-user-ns? (sc/nsc-new "vs.core"))))
  (is (true? (an/cost-user-ns? (sc/nsc-new "eve.core"))))
  (is (true? (an/cost-record-wanted? (an/cost-user-ns? (sc/nsc-new "vs.core")) nil)))
  (is (false? (an/cost-record-wanted? (an/cost-user-ns? (sc/nsc-new "eve.core")) nil)))
  (an/ty-arm! 2)
  (is (true? (an/cost-record-wanted? (an/cost-user-ns? (sc/nsc-new "eve.core")) nil)))
  (an/ty-arm! false))
