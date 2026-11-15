;; CC-STREAM-05 — `offer!` never parks.
;;
;; Severity: missing (gap doc §12-A).
;; Steps: (def s (stream)); (offer! s 1) with no reader parked → false; then park a
;;   reader on a worker, (offer! s 2) → true and the reader gets 2; then (close! s),
;;   (offer! s 3) → false. Each call wrapped in a 1s watchdog — a park is a failure.
;; Expected (VSv1): hands off only if a reader is parked, else false immediately;
;;   false on closed (1b37d45e:src/vs/runtime.js:6064).
;; HOSTLESS HALF + MESH ROW (L09 round 5, M1): the no-reader and closed halves are here; the parked-reader half needs a second
;; thread parked in `<!!` and is the mesh row `l09-cc-stream-05-mesh` (vs/wasm-threads/tests/run.py, program
;; progs/l09_cc_stream_05.vs: all three halves under real workers), `--only l09-cc-stream-05-mesh`. Measured before the split,
;; chain18 gen2 + member link: 5 passed, 3 failed (the parked-reader testing).
(ns cc-stream-05-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(deftest offer!-never-parks
  (testing "no reader parked → false, returns without blocking"
    (let [s (stream)
          v (watch 1000 (fn [] (offer! s 1)))]
      (is (not= ::tripped v) "offer! did not park")
      (is (= false v))))
  (testing "closed stream → false, returns without blocking"
    (let [s (stream)]
      (close! s)
      (let [v (watch 1000 (fn [] (offer! s 3)))]
        (is (not= ::tripped v) "offer! did not park")
        (is (= false v))))))
