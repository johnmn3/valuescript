;; vs-test-timeout: 1200 — measured 2026-11-27: a program composing eve (served from its records) compiled and ran in 7.5-11.8 min at one worker on a 4-core box
(ns eve-deref-test
  "core's deref of an eve type (core.vs prog-h-eve-deref-impl / prog-h-eve-proto-impl): eve's host-deftype writes
   clojure.lang.IDeref, which eve's VS types adapter realizes as eve.core's IDeref (-deref); core's deref answers it,
   and (deref x ms v) answers through eve.thread.future's IFuture -deref-within. eve's promise needs no worker thread,
   so this runs on the test runner's one thread. Expected values: Clojure's deref of a promise (JVM 1.12.0)."
  (:require [clojure.test :refer [deftest is testing]]
            [eve.thread.future :as fut]))

(deftest deref-of-an-eve-type
  (testing "@ and deref of a delivered eve promise"
    (let [p (fut/promise)]
      (fut/deliver p 42)
      (is (= 42 @p))
      (is (= 42 (deref p)))))
  (testing "the timed deref: a delivered promise's value; an undelivered one's timeout value"
    (let [p (fut/promise)] (fut/deliver p :v) (is (= :v (deref p 50 :t))))
    (is (= :t (deref (fut/promise) 20 :t)))))
