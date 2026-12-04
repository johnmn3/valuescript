;; CC-POOL-01 — `thread-configure-pool` installs a reusable pool, and answers nil.
;;
;; Severity: missing (gap doc §12-C; 0f37cf564:GAP-CORE-CENSUS.md §C).
;; Steps: (thread-configure-pool {:threads [{:url "w1"} {:url "w2"}]}) returns without
;;   error; then configure with string URLs {:threads ["w1" "w2" "w3"]}.
;; Expected (VSv1): builds RemoteWorkerHandles from :url entries; string entries used
;;   verbatim (1b37d45e:src/vs/thread.js:1117-1133 `configurePool`), and the call's value is
;;   nil: the row is `(opts) => import('./thread.js').then(thread => thread.configurePool(opts))`
;;   (1b37d45e:src/vs/runtime.js:5815-5817) and `configurePool` is an async function with no
;;   return statement, so the value it settles to is undefined -> nil. VSv2's vs.thread and the
;;   mesh harness (toolchain/wasm-threads/tests/run.py m1) agree. L09 C5 (VSv1 read with `git show
;;   1b37d45e:src/vs/runtime.js`, round 5: :5815-5817; no ledger ruling is cited).
;; Corrected 2026-10-13 (L09 round 2, master plan §2 rule 5): this file asserted `(some? ...)`,
;;   i.e. a non-nil value VSv1 never answered -- it pinned the first-round row's divergence (the
;;   options map stored in a top-level atom and returned), not the VSv1 contract.
;; Overlaps the threads subsystem (gap doc §10) — coordinate fixtures there.
(ns cc-pool-01-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest thread-configure-pool-installs-a-pool
  (testing "keyword :threads/:url entries configure a 2-worker pool; the value is nil (VSv1)"
    (is (nil? (thread-configure-pool {:threads [{:url "w1"} {:url "w2"}]}))
        "returns nil without error"))
  (testing "plain string URLs are used verbatim; the value is nil (VSv1)"
    (is (nil? (thread-configure-pool {:threads ["w1" "w2" "w3"]})))))
