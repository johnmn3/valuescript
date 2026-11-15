;; CC-POOL-03 — `thread-shutdown` terminates the pool and returns nil.
;;
;; Severity: missing (gap doc §12-C).
;; Setup: pool configured (CC-POOL-01).
;; Steps: configure pool, run one thread-pcalls, call (thread-shutdown); assert it
;;   returns nil and the process exits promptly (no lingering worker handles holding
;;   the event loop open).
;; Expected (VSv1): terminates pool workers and all spawned handles; unrefs so the
;;   event loop can exit (1b37d45e:src/vs/runtime.js:6186; 1b37d45e:src/vs/thread.js:1354).
;; HARNESS CONSTRAINT: shutdown kills workers, so the file's own process is the only one it may run in (`vs test` runs one process
;; per file). The process-exit half ("no lingering worker handle holds the event loop open") is the mesh row `l09-cc-pool-03-mesh`
;; (vs/wasm-threads/tests/run.py, program progs/l09_cc_pool_03.vs: rc 0 inside the row's bound after a shutdown on real workers).
;; Hostless result (L09 round 5, M1; chain18 gen2 + member link carrying prog--thread-pcalls--&, audit B1): PASS 2/0 -- the
;; red this file carried (`thread-pcalls` unreachable at one fn through the old plain row's rest vector) was B1's.
(ns cc-pool-03-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest thread-shutdown-returns-nil
  (testing "shutdown terminates the pool and returns nil"
    (thread-configure-pool {:threads ["w1" "w2"]})
    (is (= [1] (thread-pcalls (fn [] 1))))
    (is (nil? (thread-shutdown)))))
