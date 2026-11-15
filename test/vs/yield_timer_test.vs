;; gaps: ASYNC-07 · constraints: C15; needs L15 G6 (timers)
;;
;; The callback half of C15 (VSv1 1b37d45e:src/vs/thread.js:1913-1930): a body that returns without yielding but
;; scheduled a timer keeps its future pending until the timer's `yield`; the joined value is that yield's. Needs
;; `js/setTimeout` and a task loop the future's join can drain: L15 G6 (host-interop timers, VSv2's CLJS task loop
;; vs/src/vs/cljs.vs:850-930). On the committed builder `js/setTimeout` trips (`RUN-TRIP form 1 js/setTimeout`).
(ns yield-timer-test
  "L13 C15: yield from a timer callback."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest yield-from-a-timer-callback
  (testing "the first yield from a callback the body scheduled settles the future"
    (is (= 99 @(future (js/setTimeout #(yield 99) 50) 0)))))
