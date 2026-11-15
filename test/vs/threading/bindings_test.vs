;; gaps: T6 · constraints: C7
;;
;; Binding conveyance into a future (Clojure: `future` conveys the bindings in force at its creation, binding-conveyor-fn;
;; VSv1 runtime.js _conveyedBindings :5733-5760), on one thread. The mesh half -- a worker reads the conveyed value and
;; two concurrent futures each see their own binding -- is vs/wasm-threads/tests/progs/bindings.vs under run.py.
;; pmap's conveyance (L05 round 3 MF3) is red by design on the committed builder and lives in
;; vs/test-xfail/threads-workers/bindings_pmap_test.vs (master plan section 2 rule 5).
(ns bindings-test
  "L05 C7: binding conveyance on one thread."
  (:require [clojure.test :refer [deftest testing is]]))

(def ^:dynamic *x* 1)

(deftest future-conveys-the-binding
  (testing "a future made inside a binding reads the bound value"
    (is (= 2 (binding [*x* 2] @(future *x*)))))
  (testing "a binding made inside a future body is its own"
    (is (= [3 4] (let [a (future (binding [*x* 3] *x*))
                       b (future (binding [*x* 4] *x*))]
                   [@a @b]))))
  (testing "the root is untouched"
    (is (= 1 *x*))))
