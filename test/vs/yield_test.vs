;; gaps: ASYNC-07 · constraints: C15
;;
;; One semantics across eve, VS and cljs-thread (2026-10-12: "yield works the same across eve, vs and
;; cljs-thread"). VSv1: 1b37d45e:src/vs/thread.js:1913-1930, 2026-2028 (the per-call yield scope) and
;; 1b37d45e:test/cljs-thread-originals/eve_batch5_validation_test.cljs:95-103; 1b37d45e:src/vs/runtime.js:6185 (the
;; main-thread binding: `yield` returns its argument). Inside a spawn or future body the joined value is the first
;; value given to `yield` -- from the body or from a callback it scheduled -- or the body's value if nothing was
;; yielded; outside any spawn or future `yield` returns its argument.
(ns yield-test
  "L13 C15: yield."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest yield-outside-a-future
  (testing "outside a spawn or future, yield returns its argument"
    (is (= 7 (yield 7)))
    (is (nil? (yield nil)))))

(deftest yield-delivers-the-value
  (testing "inside a future body, the first yielded value is the joined value"
    (is (= 42 @(future (yield 42))))))

(deftest first-yield-wins
  (testing "the body continues after a yield, but the future was settled by the first"
    (is (= 1 @(future (yield 1) (yield 2) 3)))))

(deftest no-yield-is-the-body-value
  (testing "a body that never yields joins its own value"
    (is (= 3 @(future 3)))))

(deftest yield-scope-is-per-future
  (testing "a nested future's yield settles the inner future only"
    (is (= [10 20]
           [@(future (yield 10))
            @(future (let [inner (future (yield 5))] (yield 20)))]))
    (is (= 5 @(future (deref (future (yield 5))))))
    (is (= 9 (do @(future (yield 1)) (yield 9))) "the scope is gone once the future has run")))

(deftest yield-in-spawn
  (testing "spawn is a future body too"
    (is (= 11 @(spawn (yield 11) 12)))))
