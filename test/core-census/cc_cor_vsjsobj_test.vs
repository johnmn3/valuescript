;; vs-test-timeout: 120
;; CC-COR-VSJSOBJ — `vs.core/vs-js-obj` infinitely recurses (live bug).
;;
;; Severity: correctness — fails today (gap doc §12 List 2; plan §New findings).
;; Steps: run (vs.core/vs-js-obj :a 1); observe `wasm trap: call stack exhausted`.
;; Expected: the renamed target behaves like the old name — returns the same
;;   {:a 1} object as bare (js-obj :a 1).
;; Actual (VSv2, verified 2026-10-11): infinite self-recursion —
;;   (defn vs-js-obj [& kvs] … (apply js-obj kvs)) at vs/src/vs/core.vs:69; inside
;;   core.vs the bake's `vs-` naming convention rebinds bare `js-obj` to
;;   vs.core/vs-js-obj itself (vs/src/vs/core.vs:60-75). Measured: ~8s to
;;   `wasm trap: call stack exhausted` on j.slaa.us — hence the 120s timeout header
;;   (default 60s would also do, but the trap must never read as a suite hang).
;; Meanwhile bare (js-obj :a 1) WORKS in user code (→ {:a 1}), contradicting the
;; census's "compiler-internal TRIP! rows only" claim — locked in by CC-REN-04.
;; When fixed, the deftest below passes: qualified and bare forms agree.
(ns cc-cor-vsjsobj-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest qualified-vs-js-obj-matches-bare-js-obj
  (testing "the renamed target behaves like the old name"
    (is (= {:a 1} (vs.core/vs-js-obj :a 1))))
  (testing "bare js-obj still works (CC-REN-04 lock-in, repeated for adjacency)"
    (is (= {:a 1} (js-obj :a 1)))))
