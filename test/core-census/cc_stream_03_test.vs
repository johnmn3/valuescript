;; CC-STREAM-03 — `close!` / `closed?` lifecycle.
;;
;; Severity: missing (gap doc §12-A).
;; Steps: (def s (stream)); (closed? s) → false; (close! s); (closed? s) → true;
;;   (close! s) again — idempotent, returns the stream.
;; Expected (VSv1): close! CAS-transitions the state word to CLOSED and notifies parked
;;   parties; pending readers get nil; pending writers are rejected/acked
;;   (1b37d45e:src/vs/runtime.js:6023, :6030). Caveat from VSv1: a value in an in-flight
;;   HANDOFF can be lost if close! races it — callers must drain first.
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both `closed?` and `close!`.
;;   Note: bare `close!` does NOT resolve in user code today; the name exists only as
;;   ns-local defns (nrepl/server.vs:61, watcher.vs:106, eve_disk.vs:1144).
(ns cc-stream-03-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest close!-closed?-lifecycle
  (testing "a fresh stream is open"
    (let [s (stream)]
      (is (not (closed? s)))))
  (testing "close! closes; closed? reflects it"
    (let [s (stream)]
      (close! s)
      (is (closed? s))))
  (testing "close! is idempotent and returns the stream"
    (let [s (stream)]
      (close! s)
      (is (identical? s (close! s)))
      (is (closed? s)))))
