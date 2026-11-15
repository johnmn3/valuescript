;; The language's `future` / `@@` deref, binding conveyance and nesting, on the wasm leg. Cross-worker
;; notification through JS `SharedArrayBuffer` + `Atomics.wait` / `notify` is not covered here: it has no
;; wasm-leg form.
;;
(ns future-primitives-test
  "`future` primitives, adapted from cljs-thread/future_test.cljs.
   Tests: simple future, binding conveyance (a dynamic binding seen
   inside the future's body), nested future."
  (:require [clojure.test :refer [deftest is testing]]))

;; ---------------------------------------------------------------------------
;; Basic future tests
;; ---------------------------------------------------------------------------

(deftest simple-future
  (testing "Simple future returns result"
    (is (= 42 @@(future (+ 40 2))))))

(deftest future-with-binding
  (testing "Future with binding conveyance"
    (let [x 10]
      (is (= 20 @@(future (* x 2)))))))

(deftest nested-future
  (testing "Nested future doesn't deadlock"
    (is (= 99 @@(future @@(future 99))))))

;; -- Print results --

(let [r (deref *test-results*)]
  (println (str "\nfuture-primitives-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
