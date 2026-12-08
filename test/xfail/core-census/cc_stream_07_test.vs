;; gaps: CC-STREAM-07 · constraints: L09 round 5 M1 (mesh-only)
;; CC-STREAM-07 — cross-thread rendezvous over SAB (worker A writes, worker B reads).
;;
;; MESH-ONLY (L09 round 5, M1; master plan rule 5: no permanently red file in the default suite). Every assertion is a worker-to-worker handoff.
;; No `vs test` run supplies it: a hostless `future` runs eagerly on the calling thread, so there is no second thread.
;; Measured 2026-10-14 ET (chain18 gen2 + this branch's member link): FAIL(timeout 60s): the reader future never gets a writer.
;; The mesh row that proves it: `l09-cc-stream-07-mesh` in vs/wasm-threads/tests/run.py (program
;; vs/wasm-threads/tests/progs/l09_cc_stream_07.vs, the same assertions): `python3 vs/wasm-threads/tests/run.py --host wasmtime
;; --no-perf --only l09-cc-stream-07-mesh`. This file moves to vs/test/ the day a hostless run can carry two threads.
;;
;; Severity: missing (gap doc §12-A).
;; Steps: worker B parks in (<!! s); worker A does (>!! s :ping); assert B receives
;;   :ping. Repeat with 4 workers doing 250 handoffs each on one stream; assert all
;;   1000 values arrive exactly once. 30s watchdog — a missed wakeup is a hang.
;; Expected (VSv1): direct SAB coordination, no postMessage
;;   (1b37d45e:src/vs/runtime.js §B.5 header comment).
(ns cc-stream-07-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(deftest cross-thread-rendezvous-pair
  (testing "worker A (>!! s :ping), worker B (<!! s): B receives :ping"
    (let [s (stream)
          rb (future (<!! s))
          _ (future (>!! s :ping))
          v (watch 30000 (fn [] @rb))]
      (is (not= ::tripped v) "no missed wakeup")
      (is (= :ping v)))))

(deftest cross-thread-rendezvous-fan-in
  (testing "4 workers × 250 handoffs on one stream: 1000/1000 values exactly once"
    (let [s (stream)
          n 1000
          reader (future (doall (repeatedly n (fn [] (<!! s)))))
          _writers (doall (for [w (range 4)]
                            (future (doseq [i (range 250)]
                                      (>!! s (+ (* w 250) i))))))
          got (watch 30000 (fn [] @reader))]
      (is (not= ::tripped got) "no missed wakeup over 1000 handoffs")
      (when (not= ::tripped got)
        (is (= n (count got)))
        (is (= (set (range n)) (set got)) "each value exactly once")))))
