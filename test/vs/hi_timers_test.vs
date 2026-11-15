;; vs-test-timeout: 120
;; work: L15 host-interop · constraint: C24, gap G6
;; VSv1 citation: js/setTimeout, js/setInterval, js/clearTimeout, js/clearInterval, js/queueMicrotask (Node's timer API);
;; 2026-10-12: "We have to have timers."
;; The task loop is the core's (vs.core run-loop!: microtasks, then due timers in due order -- same due time in set
;; order -- then the host's wait). A program that scheduled anything runs it after its last top-level form (a Node
;; program's shape); a test drains it explicitly with (run-loop!), because a deftest runs where it is written.
;; The same program text runs under each host's driver (vs/test-hosts/<host>/timers_core_test.py), so the wait --
;; WASI poll_oneoff, which every host serves -- is exercised on each.
;; RED on the committed builder: `run-loop!` is unresolved and `js/setTimeout` a bare placeholder (RUN-TRIP form N js/setTimeout): no task loop
;; outside the CLJS dialect.
(ns hi-timers-test
  "L15 C24: js/setTimeout and friends run on the core's task loop."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c24-timeouts-fire-in-due-order
  (let [log (atom [])]
    (js/setTimeout (fn [] (swap! log conj :b)) 20)
    (js/setTimeout (fn [] (swap! log conj :a)) 10)
    (run-loop!)
    (is (= [:a :b] @log) "due order, not set order")))

(deftest hi-c24-same-delay-fires-in-set-order
  (let [log (atom [])]
    (js/setTimeout (fn [] (swap! log conj :x)) 10)
    (js/setTimeout (fn [] (swap! log conj :y)) 10)
    (run-loop!)
    (is (= [:x :y] @log))))

(deftest hi-c24-arguments-after-the-delay-reach-the-callback
  (let [log (atom nil)]
    (js/setTimeout (fn [a b] (reset! log [a b])) 5 :p :q)
    (run-loop!)
    (is (= [:p :q] @log))))

(deftest hi-c24-interval-fires-until-cleared
  (let [n (atom 0)
        id (atom nil)]
    (reset! id (js/setInterval (fn [] (swap! n inc) (when (= 3 @n) (js/clearInterval @id))) 10))
    (run-loop!)
    (is (= 3 @n) "three firings, then clearInterval stops it")))

(deftest hi-c24-a-cleared-timeout-never-fires
  (let [log (atom [])
        t (js/setTimeout (fn [] (swap! log conj :cleared)) 10)]
    (js/setTimeout (fn [] (swap! log conj :later)) 30)
    (js/clearTimeout t)
    (run-loop!)
    (is (= [:later] @log))))

(deftest hi-c24-a-microtask-runs-before-a-timer-due-at-0
  (let [log (atom [])]
    (js/setTimeout (fn [] (swap! log conj :timer)) 0)
    (js/queueMicrotask (fn [] (swap! log conj :micro)))
    (run-loop!)
    (is (= [:micro :timer] @log))))

(deftest hi-c24-a-timeout-waits-at-least-its-delay
  (let [t0 (System/currentTimeMillis)
        at (atom nil)]
    (js/setTimeout (fn [] (reset! at (System/currentTimeMillis))) 50)
    (run-loop!)
    (is (some? @at))
    (is (>= (- @at t0) 50) "the callback ran no earlier than 50 ms after it was set")))

(deftest hi-c24-a-throwing-callback-is-reported-and-the-loop-continues
  (let [log (atom [])]
    (js/setTimeout (fn [] (throw (ex-info "boom" {}))) 5)
    (js/setTimeout (fn [] (swap! log conj :after)) 15)
    (run-loop!)
    (is (= [:after] @log))))

(deftest hi-c24-a-timer-a-callback-sets-fires-in-the-same-loop
  (let [log (atom [])]
    (js/setTimeout (fn [] (swap! log conj :outer) (js/setTimeout (fn [] (swap! log conj :inner)) 5)) 5)
    (run-loop!)
    (is (= [:outer :inner] @log))))

(deftest hi-c24-a-microtask-queued-by-a-timer-runs-before-the-next-timer
  (let [log (atom [])]
    (js/setTimeout (fn [] (js/queueMicrotask (fn [] (swap! log conj :micro))) (swap! log conj :timer)) 0)
    (js/setTimeout (fn [] (swap! log conj :next)) 0)
    (run-loop!)
    (is (= [:timer :micro :next] @log))))

(deftest hi-c24-a-timeout-cleared-by-an-earlier-callback-due-together-never-runs
  (let [log (atom []) b (atom nil)]
    (js/setTimeout (fn [] (swap! log conj :a) (js/clearTimeout @b)) 5)
    (reset! b (js/setTimeout (fn [] (swap! log conj :b)) 5))
    (run-loop!)
    (is (= [:a] @log))))

(deftest hi-c24-set-timer-is-the-same-queue
  (testing "set-timer! (the CLJS dialect's spelling, vs.cljs aliases it) and js/setTimeout share one loop and one order"
    (let [log (atom [])]
      (set-timer! (fn [] (swap! log conj :st)) 10 false)
      (js/setTimeout (fn [] (swap! log conj :js)) 5)
      (run-loop!)
      (is (= [:js :st] @log)))))

(deftest hi-c24-host-hooks-serve-the-wait
  (testing "a host's hooks (vs.core/set-task-host!): the loop asks :pending? and lets :wait deliver events"
    (let [log (atom []) owed (atom 2)]
      (vs.core/set-task-host! {:pending? (fn [] (> @owed 0))
                               :wait (fn [ms] (swap! owed dec) (swap! log conj [:event @owed]))})
      (js/setTimeout (fn [] (swap! log conj :timer)) 0)
      (run-loop!)
      (vs.core/set-task-host! nil)
      (is (= [:timer [:event 1] [:event 0]] @log)))))

(deftest hi-c24-a-future-body-that-scheduled-a-yield
  (testing "a future whose body returned without yielding but set a timer settles with the timer's yield (L13 C15)"
    (is (= 99 @(future (js/setTimeout #(yield 99) 20) 0)))))
