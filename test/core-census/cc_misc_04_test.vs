;; CC-MISC-04 — `set-defer-seal!` toggles lazy SHA sealing, returns previous.
;;
;; Severity: missing (gap doc §12-E).
;; Steps: (set-defer-seal! true) → previous value (boolean);
;;   (set-defer-seal! false) → true; second (set-defer-seal! false) → false.
;; Expected (VSv1): manual toggle for user code — enables lazy SHA on slab writes;
;;   escape hatch for reduce/loop bodies that bypass `transduce` but want to avoid
;;   per-op seal cost (1b37d45e:src/vs/runtime.js:4863).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `set-defer-seal!`.
;; Perf note: the EFFECT (seal-cost avoidance) needs allocator SHA-seal
;;   instrumentation; see plan §Can't-test — that fixture belongs to the allocator
;;   subsystem plan. This test pins the toggle contract only.
(ns cc-misc-04-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest set-defer-seal!-toggle-contract
  (testing "each call returns the previous flag value; argument is boolean-coerced"
    (is (boolean? (set-defer-seal! true)) "previous value is a boolean")
    (is (true? (set-defer-seal! false)) "previous was the true just set")
    (is (false? (set-defer-seal! false)) "previous was the false just set")))
