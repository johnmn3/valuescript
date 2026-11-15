;; gaps: ASYNC-01 ASYNC-02 ASYNC-11 ASYNC-13 · constraints: C1 C2 C3 C4 C5 C7
;;
;; The serial leg of the future contract (one thread: the body runs at creation, on the caller, C1).
;; VSv1: 1b37d45e:src/vs/runtime.js `_dispatchIntoVFuture` :160-188 (a future's body starts at creation),
;; `thread-future` :5732-5777 (bindings conveyed at creation). Clojure: `future` submits at creation; `deref` blocks
;; until done and answers the value; `(deref f ms tv)` answers tv once ms elapse; a thrown body rethrows
;; java.util.concurrent.ExecutionException with the thrown value as the cause on every deref; `future-cancel` of a
;; done future answers false; `future?` is true of exactly a Future. The mesh half of these contracts (a body on a
;; worker, deref that waits, a 10 ms timeout that bounds a 500 ms body) is vs/wasm-threads/tests/progs/{future_runs,
;; future_done,deref_timeout,future_cancel}.vs.
(ns future-runs-test
  "L13 C1-C5, C7: futures run without a deref; deref answers the value; the type; cancel; exceptions."
  (:require [clojure.test :refer [deftest testing is]]))

(def ^:dynamic *x* 1)

(deftest future-body-runs-without-deref
  (testing "C1: a future nobody dereferences still runs"
    (is (= 1 (let [a (atom 0)] (future (swap! a inc)) (Thread/sleep 50) @a)))))

(deftest deref-answers-the-value
  (testing "C2: @ of a future is its body's value (ASYNC-13: the value, not a stashed Promise)"
    (is (= 3 @(future (+ 1 2))))
    (is (= :x @(future :x)))
    (is (nil? @(future nil)))))

(deftest done-after-deref
  (testing "C2: future-done? and realized? are true once the future is done"
    (let [f (future 1)]
      @f
      (is (true? (future-done? f)))
      (is (true? (realized? f))))))

(deftest future-conveys-bindings-at-creation
  (testing "C1/C2: the bindings in force when the future is made are the ones its body reads"
    (is (= 2 (let [f (binding [*x* 2] (future *x*))] @f)))
    (is (= 1 (let [f (future *x*)] (binding [*x* 3] @f))))))

(deftest deref-timeout-serial
  (testing "C3 (serial leg): the body ran at creation, so a timed deref answers the value; no body runs twice"
    (is (= :done (deref (future :done) 10 :timeout)))
    (let [a (atom 0)
          f (future (swap! a inc))]
      (deref f 10 :timeout)
      @f
      (deref f 10 :timeout)
      (is (= 1 @a) "the body ran exactly once"))))

(deftest cancel-done-future
  (testing "C4: future-cancel of a done future answers false and does not mark it cancelled"
    (let [f (future 1)]
      @f
      (is (= [false false] [(future-cancel f) (future-cancelled? f)])))))

(deftest future-type
  (testing "C5: a future is its own type (VSv1: the VFuture slab type), not an atom"
    (is (= "java.util.concurrent.FutureTask" (.getName (type (future 1)))))
    (is (true? (future? (future 1))))
    (is (false? (future? (atom 1))))
    (is (false? (future? 1)))))

(deftest vfuture-resolve-serial
  (testing "C6 (serial half): a bare (vfuture) is settled by vfuture-resolve, once; a deref then answers the value"
    (let [vf (vfuture)]
      (is (true? (future? vf)))
      (is (true? (vfuture-resolve vf 99)))
      (is (= 99 @vf))
      (is (false? (vfuture-resolve vf 100)) "a settled future is not settled twice")
      (is (= 99 @vf)))))

(deftest exception-through-deref
  (testing "C7 (ASYNC-11): a thrown body rethrows ExecutionException with the thrown value as its cause, every deref"
    (let [f (future (throw (ex-info "boom" {:code 42})))
          probe (fn [] (try @f (catch java.util.concurrent.ExecutionException e
                                 [(.getSimpleName (type e)) (ex-data (ex-cause e))])))]
      (is (= ["ExecutionException" {:code 42}] (probe)))
      (is (= ["ExecutionException" {:code 42}] (probe)) "a second deref throws the same"))))
