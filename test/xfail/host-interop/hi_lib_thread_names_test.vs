;; gaps: L15-R3-MF2 L06-C14 · constraints: L06/C14
;; work: post-L15r3 (the L15 round-3 audit's must-fix 2) -> REWRITTEN by L06 C14: THE
;; LINK's rule (boot.vs $lk_nameeq / $lk_core_serves) as it lands on vs.thread's names.
;; THE RULE THIS FILE'S FIRST VERSION PINNED: in a PROGRAM link a `vs.` def of a name the template serves binds its QUALIFIED
;; leaf only. The core serves thread-future (core.vs `prog--thread-future`), thread-pmap (`prog--thread-pmap--2`), thread-pmap-sync
;; (`prog--thread-pmap-sync--2`/`--3`), thread-warm-pool! (`prog--thread-warm-pool!--0`: a realized deref-able value of the pool size on both
;; spellings -- VSv1's Promise<int>, 67a2cd0d4:src/vs/runtime.js:4457-4462; L05's pool_api_test pin corrected to `@`), thread-shutdown and available-processors
;; (`prog--available-processors--0`), so with vs.thread composed and its names NOT :refer'd, the BARE names are the CORE rows, not
;; vs.thread's own. Its first version pinned the DIVERGENCE (bare available-processors 4 against vs.thread's 1; bare thread-pmap a
;; lazy seq against vs.thread's vector; bare thread-future still spawning after vs.thread/thread-shutdown). THE RECONCILIATION IS
;; L06's and is what this file pins now: vs.thread's thread-pmap / thread-pmap-sync / thread-pmap-chunked delegate to the core
;; engine rows, (available-processors) is 1 on one thread on
;; BOTH spellings (the core row answers 1 and the mesh rewire gives the TCB's --workers count to both), and the pool-closed flag is
;; ONE place (the var-table row " vs-pool-closed": core.vs prog-h-pool-closed?) written by either spelling of thread-shutdown and
;; read by either spelling of thread-future. A :refer'd name stays qualified (vs/wasm-threads/tests/progs/pool_api.vs refers them).
;; On the committed builder (chain10's) this file is GREEN for the wrong reason (MEASURED 2026-10-13 10:59 PM ET: VS-TEST files=1
;; pass=1): chain10's link predates post-L15r3's boot.vs rule, so BOTH spellings bind to vs.thread's own defs there and agree
;; trivially (an earlier header asserted RED, unmeasured). The pin means what its header says only on a builder carrying boot.vs
;; $lk_core_serves + L06's core.vs + thread.vs (the bare names the CORE rows); it stays in test-xfail until such a builder runs it
;; green, then moves to vs/test/vs.
(ns hi-lib-thread-names-test
  "L06 C14: with vs.thread composed and its names not :refer'd, the bare names and the qualified names answer the same."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread]))

(deftest hi-l06-bare-and-qualified-thread-names-agree
  (testing "available-processors: 1 on one thread, on both spellings (the mesh count is the TCB's, on both)"
    (is (= 1 (available-processors)))
    (is (= 1 (vs.thread/available-processors)))
    (is (= (available-processors) (vs.thread/available-processors))))
  (testing "thread-pmap: the core's semi-lazy seq on both spellings, the same values"
    (is (seq? (thread-pmap inc [1 2 3])))
    (is (seq? (vs.thread/thread-pmap inc [1 2 3])))
    (is (= [2 3 4] (vec (thread-pmap inc [1 2 3]))))
    (is (= [2 3 4] (vec (vs.thread/thread-pmap inc [1 2 3])))))
  (testing "thread-pmap-sync: both spellings answer the vector of f over the coll"
    (is (= [2 3 4] (thread-pmap-sync inc [1 2 3])))
    (is (= [2 3 4] (vs.thread/thread-pmap-sync inc [1 2 3]))))
  (testing "thread-warm-pool!: a realized deref-able value of the pool size on both spellings (VSv1's Promise<int>)"
    (is (= 1 @(thread-warm-pool!)))
    (is (= 1 @(vs.thread/thread-warm-pool!)))
    (is (realized? (thread-warm-pool!)))
    (is (realized? (vs.thread/thread-warm-pool!))))
  (testing "thread-future: both spellings run the thunk before shutdown"
    (is (= 7 @(thread-future (fn [] 7))))
    (is (= 7 @(vs.thread/thread-future (fn [] 7))))))

;; its own deftest LAST: the pool stays closed for the rest of the program (the one flag, either spelling)
(deftest hi-l06-shutdown-closes-the-pool-for-both-spellings
  (is (nil? (vs.thread/thread-shutdown)))
  (let [msg "thread-future: the pool was shut down (thread-shutdown)"
        say (fn [f] (try (f) :spawned (catch :default e (ex-message e))))]
    (testing "after the qualified shutdown both spellings of thread-future refuse, with the one message"
      (is (= msg (say (fn [] (thread-future (fn [] 8))))))
      (is (= msg (say (fn [] (vs.thread/thread-future (fn [] 9)))))))))
