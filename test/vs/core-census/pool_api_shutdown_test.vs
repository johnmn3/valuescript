;; gaps: CC-POOL-03 · constraints: C5
;;
;; C5, the shutdown half of pool_api_test.vs, in a file of its own: `thread-shutdown` closes the pool for the rest of the PROCESS
;; (no reopen: core.vs thread-shutdown sets the place " vs-pool-closed"), so a deftest that calls it must not share a process with
;; one that spawns -- a runner that reorders deftests would turn the spawns red (L09 round 5, audit N5). VSv1: `() => {
;; ...shutdown(); return null; }` (1b37d45e:src/vs/runtime.js:6186-6189) -> nil; a spawn after it throws
;; java.util.concurrent.RejectedExecutionException (L05 C11; ExecutorService's contract). The mesh rows are L05's
;; (progs/pool_api.vs) and l09-cc-pool-03-mesh.
(ns pool-api-shutdown-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest thread-shutdown-closes-the-pool
  (is (= 5 @(thread-future (fn [] 5))) "a spawn before shutdown runs")
  (is (nil? (thread-shutdown)))
  (is (thrown? java.util.concurrent.RejectedExecutionException (thread-future (fn [] 1)))
      "a spawn after shutdown is refused"))
