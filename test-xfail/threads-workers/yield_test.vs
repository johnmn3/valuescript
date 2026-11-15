;; gaps: T11 · constraints: C10, the plan's hostless file
;;
;; `yield` on one thread (the serial leg, where a future runs on the caller): the joined value is the first value given
;; to yield -- from the body or from a callback it schedules -- or the body's value when nothing was yielded; a nested
;; future has its own scope; outside any spawn or future yield answers its argument. One semantics across eve, VS and
;; cljs-thread (2026-10-12). VSv1: 1b37d45e:src/vs/thread.js:1913-1930, 2026-2028; runtime.js:6185;
;; 1b37d45e:test/cljs-thread-originals/eve_batch5_validation_test.cljs:95-103. The plan's four assertions plus the
;; main-thread one; the timer one needs timers on this leg (L15 G6) and keeps the file red until they land. The mesh
;; half is vs/wasm-threads/tests/progs/yield.vs and yield_timer.vs under run.py. (L13's
;; vs/test-xfail/async-futures/yield_test.vs carries the same serial contract for C15 there.)
(ns l05-yield-test
  "L05 C10: yield on one thread."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest yield-in-spawn
  (testing "@(spawn (yield (+ 40 2))) is 42"
    (is (= 42 @(spawn (yield (+ 40 2)))))))

(deftest first-yield-wins
  (testing "@(future (yield 1) (yield 2) 3) is 1"
    (is (= 1 @(future (yield 1) (yield 2) 3)))))

(deftest nested-scope
  (testing "a nested future's yield settles the inner future: @(future @(future (yield 5))) is 5"
    (is (= 5 @(future @(future (yield 5)))))))

(deftest yield-outside-any-body
  (testing "(yield 7) outside any spawn or future answers 7"
    (is (= 7 (yield 7)))))

(deftest yield-from-a-timer-callback
  (testing "@(spawn (js/setTimeout #(yield 99) 50)) is 99: the spawn stays open until the callback yields"
    (is (= 99 @(spawn (js/setTimeout #(yield 99) 50))))))
