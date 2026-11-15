;; CC-WAIT-04 — `wait-all` blocks until every member settles.
;;
;; Severity: missing (gap doc §12-B).
;; Steps: three pending futures resolved at 100/200/300ms by workers.
;;   (wait-all ws); assert returns [1 2 3] after ~300ms (5s watchdog).
;; Expected (VSv1): fast path when all settled; else per-member promise join / worker
;;   Atomics.wait loop (1b37d45e:src/vs/runtime.js:5946).
;; HOSTLESS HALF + MESH ROW (L09 round 5, M1): the value vector and the fast path are here; "it blocked until the last member
;; settled" (dt >= 250 ms) needs the members to run on other threads (hostless the sleeping futures run eagerly one after another,
;; so wait-all finds them settled) and is the mesh row `l09-cc-wait-04-mesh` (vs/wasm-threads/tests/run.py, program
;; progs/l09_cc_wait_04.vs), `--only l09-cc-wait-04-mesh`. Measured before the split, chain18 gen2 + member link: 4 passed, 1 failed (dt).
;; NOTE: as in CC-WAIT-03, sleep-then-yield futures stand in for externally-resolved
;;   VFutures until the async plan's VFuture resolve lands.
(ns cc-wait-04-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(deftest wait-all-blocks-until-every-member-settles
  (testing "returns the value vector in member order after ~300ms"
    (let [f1 (future (Thread/sleep 100) 1)
          f2 (future (Thread/sleep 200) 2)
          f3 (future (Thread/sleep 300) 3)
          ws (waitable-set [f1 f2 f3])
          t0 (System/currentTimeMillis)
          v (watch 5000 (fn [] (wait-all ws)))
          dt (- (System/currentTimeMillis) t0)]
      (is (not= ::tripped v) "wait-all returned (did not hang)")
      (when (not= ::tripped v)
        (is (= [1 2 3] v) "value vector in member order"))))
  (testing "fast path: all already settled returns immediately"
    (let [ws (waitable-set [(future 1) (future 2)])
          _ (Thread/sleep 100) ; let them settle
          t0 (System/currentTimeMillis)
          v (wait-all ws)
          dt (- (System/currentTimeMillis) t0)]
      (is (= [1 2] v))
      (is (< dt 2000) "fast path, no blocking"))))
