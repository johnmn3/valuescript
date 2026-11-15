;; gaps: T12 · constraints: C11
;;
;; The pool control surface on one thread (the serial leg: no worker mesh), VSv1 1b37d45e:src/vs/thread.js:1117-1136,
;; 1322-1354 and src/vs/runtime.js:5815-5847, 6186-6195. On one thread the pool is the caller: its size is 1, a
;; future runs on the caller, `thread-pcalls` answers the values in order, the pool is warm, a configuration is kept
;; and nil answered. The mesh half (`--workers 2`: size 2, the calls on workers 1 and 2) is
;; vs/wasm-threads/tests/progs/pool_api.vs under run.py; `thread-shutdown` is pool_shutdown_test.vs (it closes the pool
;; for the rest of the program).
(ns pool-api-test
  "L05 C11: pool control on one thread."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :as th]))

(deftest pool-size-is-one-thread
  (testing "available-processors is the pool's thread count: 1 with no worker mesh"
    (is (= 1 (th/available-processors))))
  (testing "the pool is warm: thread-warm-pool! answers a realized deref-able value of its size (VSv1's Promise<int>,
            67a2cd0d4:src/vs/runtime.js:4457-4462, derefed by its consumer bench/1brc/idiomatic_1brc_fold.vs:78; the
            first pin here read a bare number -- corrected to VSv1's shape by L06 C14/C16, 2026-10-13)"
    (is (= 1 @(th/thread-warm-pool!)))
    (is (realized? (th/thread-warm-pool!)))))

(deftest pcalls-in-order
  (testing "thread-pcalls runs every fn as a future and answers their values in order"
    (is (= [1 2] (vec (th/thread-pcalls (fn [] 1) (fn [] 2)))))
    (is (= [:a :b :c] (vec (th/thread-pcalls (fn [] :a) (fn [] :b) (fn [] :c)))))
    (is (= [] (vec (th/thread-pcalls))))))

(deftest configure-keeps-the-options
  (testing "thread-configure-pool keeps its options for thread-pool-config and answers nil"
    (is (nil? (th/thread-configure-pool {:threads 4})))
    (is (= {:threads 4} (th/thread-pool-config)))))

(deftest worker-identity-on-main
  (testing "the main thread is worker 0 and not a worker"
    (is (= 0 (th/worker-id)))
    (is (false? (th/thread-worker?)))))
