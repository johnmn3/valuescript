;; gaps: APF-8 · constraints: C16
;;
;; C16: (thread-warm-pool!) answers a deref-able realized value whose deref is the pool size (available-processors):
;; @(thread-warm-pool!) is 1 hostless and --workers N under the mesh — VSv1 67a2cd0d4:src/vs/runtime.js:4461-4463
;; ('thread-warm-pool!' → thread.warmPool, a promise the consumer derefs) and its consumer
;; 67a2cd0d4:bench/1brc/idiomatic_1brc_fold.vs:73-78 ((def warmup-done @(thread-warm-pool!)) before the hot
;; pipeline). Under the mesh the host spawns every worker before _start, so warming is a no-op that answers the count;
;; the row answers a realized delay ((deref (delay 4)) → 4 on this builder, @4 throws). The mesh half is the C7 prog
;; (`l06-c16 pool=` must equal `procs=`).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `RUN-TRIP form 0
;; thread-warm-pool!` (R2b re-measured: a roster row with no body, core_vars.vs:416). Green on a builder carrying
;; L06's core.vs; then moves to vs/test/vs/auto-parallel/.
(ns l06-c16-thread-warm-pool-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest l06-c16-thread-warm-pool-answers-the-pool-size
  (is (= 1 @(thread-warm-pool!)))
  (is (= (available-processors) @(thread-warm-pool!)))
  (is (realized? (thread-warm-pool!))))
