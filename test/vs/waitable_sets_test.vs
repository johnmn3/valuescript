;; gaps: ASYNC-03 · constraints: C9
;;
;; VSv1: 1b37d45e:src/vs/runtime.js :5864-5975 (waitable-set / poll-any / poll-all / wait-any / wait-all over
;; VFutures). `waitable-set` takes a collection of futures: every element is kept as a member, a non-future
;; member stays inert and never reads as settled, and a non-collection argument throws; `poll-any` answers
;; [future value] of a settled member or nil; `poll-all` the members' values in member order, nil while any member
;; is pending; `wait-any` blocks for the first member to settle and answers [future value]; `wait-all` blocks for
;; every member and answers the values in member order. Serial leg: every member ran at creation, so every member is
;; done; the "pending" assertions (nil from poll-any/poll-all, wait-any by time) are the mesh progs
;; vs/wasm-threads/tests/progs/{wait_any,poll_pending}.vs.
(ns waitable-sets-test
  "L13 C9: waitable sets over futures."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest waitable-set-shape
  (testing "a set of futures is a waitable set; anything else is not; members are kept, non-futures inert"
    (is (true? (waitable-set? (waitable-set [(future 1) (future 2)]))))
    (is (false? (waitable-set? 42)))
    (is (false? (waitable-set? [(future 1)])))
    (is (true? (waitable-set? (waitable-set nil))) "an empty set is still a waitable set")
    ;; Fix wave D correction: this row previously asserted (thrown? ... (waitable-set [42])), citing
    ;; runtime.js:5875 as a TypeError for a non-VFuture member. Read at the cited source
    ;; (1b37d45e:src/vs/runtime.js:5864-5895), :5875 is the throw for a NON-COLLECTION argument;
    ;; a non-future member of a collection is kept, inert ("Non-VFuture members stay in the list but
    ;; don't feed the signal"), and never reads as settled. That is L09 C4's contract of record and
    ;; what the shipped core.vs implements; waitable_set_kinds_test.vs pins the same rows.
    (is (true? (waitable-set? (waitable-set [42]))) "VSv1: a non-future member is kept, inert (runtime.js:5864-5895)")
    (is (nil? (poll-any (waitable-set [42]))) "an inert member never reads as settled")
    (is (thrown-with-msg? ClassCastException #"waitable-set: expected collection of VFutures" (waitable-set 42))
        "VSv1: TypeError for a non-collection argument (runtime.js:5875)")))

(deftest poll-any-done
  (testing "poll-any answers [future value] of a done member, in member order; nil for an empty set"
    (let [f1 (future 1)
          f2 (future 2)
          p (poll-any (waitable-set [f1 f2]))]
      (is (vector? p))
      (is (identical? f1 (nth p 0)) "paired with its future")
      (is (= 1 (nth p 1))))
    (is (nil? (poll-any (waitable-set []))))))

(deftest poll-all-order
  (testing "poll-all answers the values in member order once every member is done"
    (is (= [1 2] (poll-all (waitable-set [(future 1) (future 2)]))))
    (is (= [2 1] (poll-all (waitable-set [(future 2) (future 1)]))))
    (is (= [] (poll-all (waitable-set []))))))

(deftest wait-all-order
  (testing "wait-all answers the values in member order"
    (is (= [1 2 3] (wait-all (waitable-set [(future 1) (future 2) (future 3)]))))
    (is (= [] (wait-all (waitable-set []))))))

(deftest wait-any-done
  (testing "wait-any answers [future value] of a member that has settled"
    (let [f1 (future :a)
          r (wait-any (waitable-set [f1]))]
      (is (identical? f1 (nth r 0)))
      (is (= :a (nth r 1))))))
