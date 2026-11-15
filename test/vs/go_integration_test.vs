(ns go-integration-test
  "Stub for cljs-thread/go_integration_test.cljs in ValueScript.

   BLOCKER: go blocks / CSP channels are NOT implemented in ValueScript.
   The original test file exercises parking deref (@@(future ...) inside
   macro bodies CPS-transformed to park via Promises) and HOF fn-boundary
   crossing (mapv/filter/reduce with parking deref predicates).

   Once CSP channels and parking transforms are available, the following
   test groups should be added:

   TODO: Phase 1 — Basic parking: @@(future ...) inside future/spawn body
         park-basic-future, park-sequential-lets, park-mixed-bindings,
         park-in-do, park-in-if

   TODO: Phase 2 — No-deref passthrough (zero overhead)
         no-deref-passthrough, no-deref-with-let

   TODO: Phase 3 — Nested future parking
         park-future-basic, park-future-sequential

   TODO: Phase 4 — Spawn parking
         park-spawn-basic

   TODO: Phase 5 — Parking with eve atoms
         park-with-atom-deref, park-with-atom-swap

   TODO: Phase 6 — fn-boundary fallback (deref inside fn → blocking)
         fn-boundary-blocks

   TODO: Phase 7 — Error propagation through parked calls
         park-error-propagation

   TODO: Phase 8 — HOF fn-boundary crossing
         park-hof-mapv, park-hof-filter, park-hof-reduce,
         park-hof-keep, park-hof-mapv-with-atom

   Total: 20 tests / ~20 assertions when all are added."
  (:require [clojure.test :refer [deftest is testing]]))

;; ---------------------------------------------------------------------------
;; Sanity check — verifies the test file loads and basic primitives work
;; ---------------------------------------------------------------------------

(deftest go-integration-sanity-check
  (testing "Sanity: future + nested deref works (blocking path, not parking)"
    (is (= 42 @@(future (+ @@(future 40) 2)))
        "Blocking nested future deref works — go parking not yet available")))

;; -- Print results --

(let [r (deref *test-results*)]
  (println (str "\ngo-integration-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
