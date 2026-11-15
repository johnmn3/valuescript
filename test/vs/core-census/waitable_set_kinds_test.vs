;; gaps: CC-WAIT-01 CC-WAIT-06 · constraints: C4
;;
;; C4: `waitable-set` accepts the members VSv1 accepted and rejects what VSv1 rejected, with VSv1's message.
;; VSv1 (1b37d45e:src/vs/runtime.js:5864-5895): the argument is nil (an empty set), a JS array, any iterable, or a
;; vector/list -- every element is KEPT as a member; only VFutures subscribe to the set's signal, every other member
;; is inert ("Non-VFuture members stay in the list but don't feed the signal"). Anything that is not a collection
;; throws `TypeError('waitable-set: expected collection of VFutures')` -- the JS TypeError VSv2 spells as
;; java.lang.ClassCastException. `poll-any` reads a member as settled only when it is a settled VFuture
;; (runtime.js:5897-5905 `_isSettledVFuture`), so an inert member never answers.
;;
;; RED on the committed builder and on chain15's gen1 (corpus 49be59d30): L13's prog--waitable-set--1 (core.vs
;; WAITABLE SETS) threw "waitable-set: not a future" for any member that is not a future -- stricter than VSv1.
;; Producer (L09 round 2, C4 "with L13"; VSv1 1b37d45e:src/vs/runtime.js:5864-5895, re-read in round 5): core.vs
;; prog--waitable-set--1 keeps every element of a collection and throws only for a non-collection; poll-any /
;; poll-all read a member as settled only when it is a done future (prog-h-ws-settled?).
(ns waitable-set-kinds-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest waitable-set-member-kinds
  (testing "futures, a bare vfuture, nil and the empty vector make sets"
    (is (waitable-set? (waitable-set [(future 1)])))
    (is (waitable-set? (waitable-set [(vfuture)])))
    (is (waitable-set? (waitable-set nil)))
    (is (waitable-set? (waitable-set []))))
  (testing "a member that is not a future is kept, inert (VSv1)"
    (is (waitable-set? (waitable-set [1])))
    (is (waitable-set? (waitable-set [(stream)])))
    (is (nil? (poll-any (waitable-set [1]))) "an inert member never reads as settled")
    (let [f (future 2)]
      (is (= [f 2] (poll-any (waitable-set [1 f]))) "the settled future answers past an inert member"))))

(deftest waitable-set-rejects-a-non-collection
  (is (thrown-with-msg? ClassCastException #"waitable-set: expected collection of VFutures" (waitable-set 1))))
