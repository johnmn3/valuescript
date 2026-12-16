;; vs-test-timeout: 300
(ns ^{:vs/repl true} u4-redef-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.6, §2.8) — a redefinition within the Var's published row is accepted
   (PLAN.md §4.1; release-model G6, the positive half of TS-U4.7).

   Moved here from test/xfail/type-system/u4/u4_redef_test.vs in the commit after the eval-store fix that turned it
   green (20414fa9d, U4 §3.1: eval's (var ns/f) of a file def is now the file's Var, so an eval'd alter-var-root
   stores into it; before, it stored into a session mark that no read saw). That file keeps the refusals, red until
   step 6. Today nothing refuses a store, so this deftest is the pin that step 6's store check must leave green: a
   store whose row is within the published row goes through.

   Its checks read through the Var (`((deref #'pure-b))`). A call compiled in the file before the store keeps the old
   body; that is the direct link (docs/receipts/2026-12-12-eval-alter-var-root), unit 7's to fix."
  (:require [clojure.test :refer [deftest is testing]]))

(defn pure-b [] 1)

(deftest a-redefinition-within-the-row-is-accepted
  (is (some? (eval '(alter-var-root #'u4-redef-test/pure-b (constantly (fn [] 2))))))
  (testing "the store reached the Var. Read through the Var: a call compiled before the store keeps the old body until
            unit 7's direct-link fix (docs/receipts/2026-12-12-eval-alter-var-root)"
    (is (= 2 ((deref #'pure-b)))))
  (testing "the published row did not move"
    (is (nil? (:vs/caps (meta #'pure-b))))))
