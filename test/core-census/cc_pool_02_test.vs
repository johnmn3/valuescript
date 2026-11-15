;; CC-POOL-02 — `thread-pcalls` runs fns on the pool and returns a vector.
;;
;; Severity: missing (gap doc §12-C).
;; Setup: pool configured with 2 workers (CC-POOL-01).
;; Steps: (thread-pcalls (fn [] 1) (fn [] 2) (fn [] 3)) → [1 2 3] (a VSv1 vector, in
;;   argument order); the three bodies ran on pool workers, not the calling thread
;;   (observed via vs.thread/thread-worker?: false on the calling thread, true on a worker).
;; Expected (VSv1): each fn dispatched as a future on the pool; results joined in order
;;   (1b37d45e:src/vs/runtime.js:5844; 1b37d45e:src/vs/thread.js:1322).
;;   Note: VSv2 HAS plain `pcalls` (roster + prog--pcalls) — the gap is specifically
;;   the `thread-` pool variant.
;; HOSTLESS HALF + MESH ROW (L09 round 5, M1): the ordered vector and the calling thread's identity are asserted here; that each
;; body ran on a POOL WORKER is mesh-only (hostless `th/thread-worker?` is false on the one thread): row `l09-cc-pool-02-mesh`
;; (vs/wasm-threads/tests/run.py, program progs/l09_cc_pool_02.vs, the CORE spelling of thread-pcalls -- audit N7), `--only
;; l09-cc-pool-02-mesh`. Measured before the split, chain18 gen2 + member link: 2 passed, 1 failed (`[true true true]`).
;; NOTE: VSv2 has no thread-id builtin; worker execution is observed through
;;   `vs.thread/thread-worker?` (vs/src/vs/thread.vs — stub false on the serial path,
;;   rewired true on workers by the threaded host).
(ns cc-pool-02-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :as th]))

(deftest thread-pcalls-ordered-vector
  (testing "results come back as an ordered vector"
    (thread-configure-pool {:threads ["w1" "w2"]})
    (is (= [1 2 3] (thread-pcalls (fn [] 1) (fn [] 2) (fn [] 3))))))

(deftest thread-pcalls-bodies-ran-and-caller-is-not-a-worker
  (testing "every body ran once; the calling thread is not a worker (the workers' side: mesh row l09-cc-pool-02-mesh)"
    (thread-configure-pool {:threads ["w1" "w2"]})
    (is (false? (th/thread-worker?)) "the calling thread is not a worker")
    (let [on-worker (atom [])]
      (thread-pcalls (fn [] (swap! on-worker conj (th/thread-worker?)))
                     (fn [] (swap! on-worker conj (th/thread-worker?)))
                     (fn [] (swap! on-worker conj (th/thread-worker?))))
      (is (= 3 (count @on-worker)) "every body ran once"))))
