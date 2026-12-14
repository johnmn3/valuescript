;; vs-test-timeout: 120
(ns u1-env-contract-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.3, §6): the session-env contracts
   units 2, 4 and 5 build against, pushed before step 4's inference fills them (the coordinator's order,
   2026-12-11 11:05 PM ET). The contract:
   - (ty-summary name) answers the env's current text for a qualified name, or nil;
   - (ty-slot-types name arity) answers one text per slot of that arity's frame from the last root inferred,
     or nil; arity is the param count, -1 for the variadic arm.
   With nothing installed and no root inferred, both answer nil for every name, and nil reads as Any (§2) —
   a correct answer, not a placeholder. Steps 4-5 fill the answers in place; the nil-for-unknown-name half of
   this contract does not change.
   Red today: the contracts land with this file; the filled answers are steps 4-5."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

(deftest ty-summary-contract
  (is (nil? (an/ty-summary "no/such-name")))
  (is (nil? (an/ty-summary "t/never-defined"))))

(deftest ty-slot-types-contract
  (is (nil? (an/ty-slot-types "no/such-name" 0)))
  (is (nil? (an/ty-slot-types "no/such-name" 2)))
  (is (nil? (an/ty-slot-types "no/such-name" -1))))
