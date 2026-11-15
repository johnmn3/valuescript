;; gaps: ASYNC-05 · constraints: C13
;;
;; VSv1: 1b37d45e:src/vs/macros.js :1060-1066 `(in target & body)` => `(thread-dispatch target (fn [] body...))`;
;; 1b37d45e:src/vs/runtime.js :5663-5730 `thread-dispatch` answers `_dispatchIntoVFuture`'s VFuture (the handle) for
;; every target: `:pool` / `:cloud-pool` run the body as a future, a provider target `:system.slot` calls the body
;; with the registered provider as its argument (`fn(resolved.provider)`, :5700-5701 -- a body made by the `in`
;; macro is `(fn [] ...)` and takes no argument, so it ignores it), an unknown target throws
;; "thread-dispatch: unknown target <target>". VSv1 has no `:inline` target; VSv2 keeps its `:inline` arm (the body
;; runs on the caller, the value is answered) as a documented extension (plan C13).
(ns in-target-test
  "L13 C13: (in target body) answers a handle."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest in-pool-answers-handle
  (testing "(in :pool body) answers a future; deref is the value"
    (is (future? (in :pool (+ 1 2))))
    (is (= 3 @(in :pool (+ 1 2))))
    (is (future? (in :cloud-pool (+ 1 2))))
    (is (= 3 @(in :cloud-pool (+ 1 2))))))

(deftest in-inline-answers-value
  (testing "(in :inline body) runs on the caller and answers the value (VSv2 extension)"
    (is (= 3 (in :inline (+ 1 2))))))

(deftest in-provider-answers-handle
  (testing "a registered provider target answers a handle whose value is the body's"
    (register-thread-provider! :p (fn [thunk] (thunk)))
    (is (future? (in :p (+ 1 2))))
    (is (= 3 @(in :p (+ 1 2))))
    (is (fn? (thread-provider :p)) "the registry answers what was registered")))

(deftest in-unknown-target
  (testing "an unregistered target throws, naming it"
    (is (thrown-with-msg? IllegalArgumentException #"unknown target :nope-not-registered"
                          (in :nope-not-registered (+ 1 2))))))
