;; CC-WAIT-02 — `poll-any` / `poll-all` never block.
;;
;; Severity: missing (gap doc §12-B).
;; Steps: one settled future (value 1), one pending future.
;;   (poll-any (waitable-set [pending settled])) → [settled-future 1];
;;   (poll-any (waitable-set [pending])) → nil;
;;   (poll-all (waitable-set [s1 s2])) → [1 2];
;;   (poll-all (waitable-set [s1 pending])) → nil.
;;   Each wrapped in a 1s watchdog.
;; Expected (VSv1): poll-any returns [vf value] vector or nil; poll-all returns value
;;   vector or nil (1b37d45e:src/vs/runtime.js:5897, :5907).
;; HOSTLESS SPELLING + MESH ROW (L09 round 5, M1): a hostless `future` runs eagerly, so the original pending member (a future
;; sleeping 30 s) blocked the one thread for 30 s (measured: FAIL timeout 60s, chain18 gen2 + member link). A pending member
;; here is a bare `(vfuture)` nobody resolves -- the VSv1 notion of pending, the same assertions. The original spelling (a
;; sleeping future pending on a real worker) is the mesh row `l09-cc-wait-02-mesh` (vs/wasm-threads/tests/run.py, program
;; progs/l09_cc_wait_02.vs), `--only l09-cc-wait-02-mesh`.
(ns cc-wait-02-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(defn- pending [] (vfuture))

(deftest poll-any-never-blocks
  (testing "a settled member is returned as [vf value]"
    (let [p (pending)
          s (future 1)
          v (watch 1000 (fn [] (poll-any (waitable-set [p s]))))]
      (is (not= ::tripped v) "poll-any did not block")
      (is (= 2 (count v)) "a [vf value] pair")
      (is (= 1 (second v)))))
  (testing "nothing settled → nil, without blocking"
    (let [v (watch 1000 (fn [] (poll-any (waitable-set [(pending)]))))]
      (is (not= ::tripped v) "poll-any did not block")
      (is (nil? v)))))

(deftest poll-all-never-blocks
  (testing "all settled → value vector in member order"
    (let [v (watch 1000 (fn [] (poll-all (waitable-set [(future 1) (future 2)]))))]
      (is (not= ::tripped v) "poll-all did not block")
      (is (= [1 2] v))))
  (testing "one pending → nil, without blocking"
    (let [s (future 1)
          v (watch 1000 (fn [] (poll-all (waitable-set [s (pending)]))))]
      (is (not= ::tripped v) "poll-all did not block")
      (is (nil? v)))))
