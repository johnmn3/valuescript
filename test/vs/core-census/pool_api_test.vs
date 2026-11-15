;; gaps: CC-POOL-01 CC-POOL-02 CC-POOL-03 · constraints: C5
;;
;; C5: the pool API answers VSv1's call shapes; its semantics are L05's (L05 C11).
;;   thread-pcalls: VSv1 `async (...fns) => thread.pcalls(...fns)` (1b37d45e:src/vs/runtime.js:5844), thread.js:1322
;;     `pcalls(...fns)`: every fn run as a pool future, their results a vector in argument order. The census work's
;;     row took `[f & args]` and applied f to each arg list (CC-POOL-02 "wrong").
;;   thread-configure-pool: VSv1 `(opts) => thread.configurePool(opts)` (runtime.js:5815), an async fn whose value
;;     is undefined -> nil.
;;   thread-shutdown: VSv1 `() => { …shutdown(); return null; }` (runtime.js:6186-6189) -> nil. A spawn after it
;;     throws java.util.concurrent.RejectedExecutionException (L05 C11; ExecutorService's contract). The sub-plan's C5
;;     text says "answers the config map" / "answers true"; VSv1's rows answer nil (cited above) and the test pins
;;     VSv1 (master plan section 2 rule 5).
;; Hostless (one thread): the fns run on the caller; the mesh rows are L05's (progs/pool_api.vs).
;; ORDER-INDEPENDENT (L09 round 5, audit N5): no deftest here shuts the pool -- `thread-shutdown` closes it for the rest of the
;; process, so its deftest is its own file, pool_api_shutdown_test.vs (`vs test` runs one process per file).
;;
;; RED on the committed builder: thread-pcalls is the census work's `[f & args]` row, so `(thread-pcalls (fn [] 1)
;; (fn [] 2))` applies the first fn to the second (ArityException), and thread-shutdown leaves later spawns working.
(ns pool-api-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest thread-pcalls-vsv1-shape
  (testing "fns in, their values out, a vector in argument order"
    (is (= [1 2] (thread-pcalls (fn [] 1) (fn [] 2))))
    (is (vector? (thread-pcalls (fn [] :a))))
    (is (= [] (thread-pcalls)))
    (is (= [3 :x "y"] (thread-pcalls (fn [] (+ 1 2)) (fn [] :x) (fn [] "y"))))))

;; `(apply thread-pcalls fns)` at any count: VSv1's `async (...fns) => thread.pcalls(...fns)` is a JS spread, so 40 fns are 40 arguments. A core
;; row reaches an `apply` past the direct-call ceiling only through prog-h-hof-applycoll's name table (L09 round 5: loop_cost's
;; `(apply thread-pcalls (repeat 1000 f))` threw "Wrong number of args (> 20) passed to a fn" before `thread-pcalls` was added to it).
(deftest thread-pcalls-apply-at-any-count
  (testing "apply spreads every fn"
    (is (= (vec (range 40)) (apply thread-pcalls (map (fn [i] (fn [] i)) (range 40)))))
    (is (= [] (apply thread-pcalls [])))))

(deftest thread-pcalls-body-throws
  (testing "a body's exception reaches the caller"
    (is (thrown? Exception (thread-pcalls (fn [] 1) (fn [] (throw (ex-info "boom" {}))))))))

(deftest thread-configure-pool-answers-nil
  (is (nil? (thread-configure-pool {:threads [{:url "http://localhost:9001"}]}))))
