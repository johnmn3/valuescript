;; The language's `future` / `spawn` family (simple, nested, closure args, `@@`), on the wasm leg.
;; Cross-worker synchronization through JS `SharedArrayBuffer` / `Int32Array` / `Atomics` /
;; `TextEncoder` — notify, a blocking call, a nested pipeline, a shared counter, store / load,
;; exchange, compare-exchange — is not covered here: it has no wasm-leg form. The section headers
;; below that carry no deftest describe those cases, so the file still maps onto the cljs-thread
;; suite it was adapted from.
(ns direct-sab-sync-test
  "`future` / `spawn` tests, adapted from cljs-thread/direct_sab_sync_test.cljs.

   Adaptations:
   - (in :db ...) → (future ...): ValueScript has no named workers, so
     work dispatched to a named target runs as a plain future
   - cljs-thread.sync tests → not included (no sync module in ValueScript)
   - the SharedArrayBuffer / Atomics cases → not included (see the
     header comment)
   - a spawn is deref'd once (@), a future twice (@@), as the tests
     below do"
  (:require [clojure.test :refer [deftest is testing]]))

;; ---------------------------------------------------------------------------
;; Basic future tests
;; ---------------------------------------------------------------------------

(deftest simple-future-test
  (testing "Simple future with deref"
    (is (= 42 @@(future (+ 40 2))))))

(deftest nested-future-test
  (testing "Nested future doesn't deadlock"
    (let [f1 (future
               (let [f2 (future 99)]
                 @f2))]
      (is (= 99 @f1)))))

;; ---------------------------------------------------------------------------
;; Cross-worker notify: one future waits, another notifies via SAB
;; ---------------------------------------------------------------------------

;; ---------------------------------------------------------------------------
;; Direct blocking call: future A computes, encodes to SAB, signals;
;; future B waits, decodes, returns result. Both launched from main thread.
;; ---------------------------------------------------------------------------

;; ---------------------------------------------------------------------------
;; Nested direct sync: 3-level pipeline via SAB
;; Level 1 computes 42 → writes to sab1
;; Level 2 reads sab1, doubles → writes 84 to sab2
;; Level 3 reads sab2 → final result
;; ---------------------------------------------------------------------------

;; ---------------------------------------------------------------------------
;; (in :target ...) → (future ...) — named workers not available
;; ---------------------------------------------------------------------------

(deftest in-as-future
  (testing "(in :db ...) dispatches work — ported as (future ...)"
    (is (= 42 @@(future (+ 40 2))))))

(deftest in-with-args-as-future
  (testing "(in :db [x y] ...) with closure vars — ported as (future ...)"
    (let [x 10 y 20]
      (is (= 30 @@(future (+ x y)))))))

;; ---------------------------------------------------------------------------
;; spawn from worker
;; ---------------------------------------------------------------------------

(deftest spawn-basic
  (testing "spawn returns correct value"
    (is (= 42 @(spawn (+ 40 2))))))

;; ---------------------------------------------------------------------------
;; SAB atomic operations (not covered here; see the header comment)
;; ---------------------------------------------------------------------------

;; ---------------------------------------------------------------------------
;; SKIPPED: sync-channel tests (make-sync-channel, deliver-response,
;;   await-response, reset-sync-channel!, large-payload, peers-have-sync-channels,
;;   deliver-await-rtt-inline) — depend on the cljs-thread.sync module, which is
;;   not available in ValueScript.
;; ---------------------------------------------------------------------------

;; -- Print results --

(let [r (deref *test-results*)]
  (println (str "\ndirect-sab-sync-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
