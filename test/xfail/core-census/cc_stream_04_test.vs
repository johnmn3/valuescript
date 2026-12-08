;; gaps: CC-STREAM-04 · constraints: L09 round 5 M1 (mesh-only)
;; CC-STREAM-04 — `>!!` / `<!!` rendezvous handoff.
;;
;; MESH-ONLY (L09 round 5, M1; master plan rule 5: no permanently red file in the default suite). Every assertion needs a second thread parked in <!! / >!!.
;; No `vs test` run supplies it: a hostless `future` runs eagerly on the calling thread, so there is no second thread.
;; Measured 2026-10-14 ET (chain18 gen2 + this branch's member link): WALLED(run: form 9 IllegalStateException ">!!: no taker is parked on the stream and one thread cannot rendezvous with itself").
;; The mesh row that proves it: `l09-cc-stream-04-mesh` in vs/wasm-threads/tests/run.py (program
;; vs/wasm-threads/tests/progs/l09_cc_stream_04.vs, the same assertions): `python3 vs/wasm-threads/tests/run.py --host wasmtime
;; --no-perf --only l09-cc-stream-04-mesh`. This file moves to vs/test/ the day a hostless run can carry two threads.
;;
;; Severity: missing (gap doc §12-A).
;; Steps: a worker thread parks in (<!! s) while the main thread does (>!! s 42);
;;   assert the reader receives 42. Then reverse the arrival order (writer parks first).
;;   Assert both orderings deliver exactly one value, that >!! returns nil, and that
;;   100 sequential handoffs lose no wakeups.
;; Expected (VSv1): rendezvous handoff, no buffering (1b37d45e:src/vs/runtime.js:6103, :6120).
;; Watchdog: every blocking wait goes through `watch` (deadline-poll on an atom); a
;;   trip is an assertion failure, never a hung suite. `vs test`'s per-file timeout
;;   (VS_TEST_TIMEOUT, default 60s) is the backstop.
(ns cc-stream-04-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(deftest put-take-rendezvous-reader-first
  (testing "reader parks first; (>!! s 42) hands off and returns nil"
    (let [s (stream)
          rf (future (<!! s))]
      (Thread/sleep 50) ; let the reader park
      (is (nil? (>!! s 42)))
      (let [v (watch 5000 (fn [] @rf))]
        (is (not= ::tripped v) "reader woke up")
        (is (= 42 v))))))

(deftest put-take-rendezvous-writer-first
  (testing "writer parks first; (<!! s) collects the parked value"
    (let [s (stream)
          wf (future (>!! s :ping))]
      (Thread/sleep 50) ; let the writer park
      (is (= :ping (<!! s)))
      (let [v (watch 5000 (fn [] @wf))]
        (is (not= ::tripped v) "writer was released")
        (is (nil? v) ">!! returns nil")))))

(deftest rendezvous-no-lost-wakeups
  (testing "100 sequential handoffs each deliver exactly once"
    (is (every? true?
                (for [i (range 100)]
                  (let [s (stream)
                        rf (future (<!! s))]
                    (>!! s i)
                    (= i (watch 5000 (fn [] @rf)))))))))
