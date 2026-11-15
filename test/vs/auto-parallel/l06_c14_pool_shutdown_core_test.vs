;; gaps: APF-6 APF-8 · constraints: C14 C16
;;
;; C14, "one pool, two spellings" -- the pins the round-1 audit asked for (N5, N6): (1) the core's `future` /
;; `future-call` share prog--thread-future with thread-future, so after `thread-shutdown` (either spelling) they throw
;; RejectedExecutionException too -- Clojure: `future` submits to Agent/soloExecutor and after `shutdown-agents` a
;; submit throws java.util.concurrent.RejectedExecutionException (ThreadPoolExecutor's contract); (2) the pool's
;; config is ONE place (" vs-pool-config"): `thread-configure-pool` of either spelling is read by `thread-pool-config`
;; of either, and either `thread-shutdown` clears it; (3) `thread-warm-pool!` takes VSv1's optional n (warmPool(n),
;; 67a2cd0d4:src/vs/runtime.js:4457-4462) and answers the pool size either way.
;;
;; RED BY DESIGN on the committed builder (chain10): its core has no closed flag and no " vs-pool-config" place, so a
;; `future` after the shutdown still runs and the bare `thread-configure-pool` writes chain10's core-only atom, which
;; the module never reads; `(thread-warm-pool! 2)` has no 1-arity row there. Green on a builder carrying L06's core.vs + thread.vs; then moves to
;; vs/test/vs/auto-parallel/. Its shutdown deftest is LAST: the pool stays closed for the rest of the program.
(ns l06-c14-pool-shutdown-core-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :as th]))

(deftest l06-c14-pool-config-is-one-place
  ;; thread-pool-config is not a roster name (VSv1 had none; the reader is vs.thread's), so the one place is read
  ;; through the module's spelling and written through both
  (th/thread-configure-pool {:threads [{:url "x"}]})
  (is (= {:threads [{:url "x"}]} (th/thread-pool-config)))
  (thread-configure-pool {:threads []})
  (is (= {:threads []} (th/thread-pool-config))))

(deftest l06-c16-warm-pool-takes-an-optional-n
  (is (= 1 @(thread-warm-pool! 2)))
  (is (= 1 @(th/thread-warm-pool! 2)))
  (is (= @(thread-warm-pool!) @(thread-warm-pool! 4))))

;; LAST: closes the pool for the rest of the program
(deftest l06-c14-shutdown-closes-core-future-and-clears-the-config
  (th/thread-configure-pool {:threads []})
  (is (nil? (th/thread-shutdown)))
  (testing "either shutdown clears the one config"
    (is (nil? (th/thread-pool-config))))
  (let [say (fn [f] (try (f) :spawned (catch :default e (ex-message e))))
        msg "thread-future: the pool was shut down (thread-shutdown)"]
    (testing "future / future-call / thread-future all refuse after the shutdown (one pool)"
      (is (= msg (say (fn [] (future 1)))))
      (is (= msg (say (fn [] (future-call (fn [] 2))))))
      (is (= msg (say (fn [] (thread-future (fn [] 3))))))
      (is (= msg (say (fn [] (th/thread-future (fn [] 4)))))))))
