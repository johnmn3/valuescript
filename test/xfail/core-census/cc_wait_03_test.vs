;; gaps: CC-WAIT-03 · constraints: L09 round 5 M1 (mesh-only)
;; CC-WAIT-03 — `wait-any` blocks until the first member settles.
;;
;; MESH-ONLY (L09 round 5, M1; master plan rule 5: no permanently red file in the default suite). Its one assertion group is "wait-any blocks until a member settles on another thread".
;; No `vs test` run supplies it: a hostless `future` runs eagerly on the calling thread, so there is no second thread.
;; Measured 2026-10-14 ET (chain18 gen2 + this branch's member link): FAIL (3 passed, 2 failed): `future` runs eagerly on the one thread, so the 30 s sleeper is not pending-in-parallel and "it blocked" cannot hold.
;; The mesh row that proves it: `l09-cc-wait-03-mesh` in vs/wasm-threads/tests/run.py (program
;; vs/wasm-threads/tests/progs/l09_cc_wait_03.vs, the same assertions): `python3 vs/wasm-threads/tests/run.py --host wasmtime
;; --no-perf --only l09-cc-wait-03-mesh`. This file moves to vs/test/ the day a hostless run can carry two threads.
;;
;; Severity: missing (gap doc §12-B).
;; Steps: two pending futures; a worker resolves the second after 200ms.
;;   (wait-any ws) on the main thread; assert it returns [f2 :b] after ~200ms
;;   (not immediately, not never — 5s watchdog).
;; Expected (VSv1): fast path if already settled; else Promise.race on main,
;;   Atomics.wait loop on the set's signal slot on workers
;;   (1b37d45e:src/vs/runtime.js:5917).
;; NOTE: VSv2 futures from `future` cannot be "resolved" externally; this probe uses a
;;   future whose body sleeps 200ms then yields :b, which is the closest available
;;   stand-in for "a worker resolves the second after 200ms". When wait-any lands with
;;   real VFuture resolve support, prefer the plan's exact setup.
(ns cc-wait-03-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest wait-any-blocks-until-first-settles
  (testing "returns the [vf value] pair for the first-settled member"
    (let [f1 (future (Thread/sleep 30000) :a)      ; still pending at wait time
          f2 (future (Thread/sleep 200) :b)        ; settles after ~200ms
          ws (waitable-set [f1 f2])
          t0 (System/currentTimeMillis)
          v (wait-any ws)   ; on the calling (main) thread, as the plan says; `vs test`'s per-file timeout is the watchdog
          dt (- (System/currentTimeMillis) t0)]
      (is (= 2 (count v)) "a [vf value] pair")
      (is (= :b (second v)) "the first-settled member won")
      (is (>= dt 150) "it blocked (not the immediate fast path)")
      (is (< dt 5000) "it did not wait forever"))))
