(ns host-interop-g6-test
  "HI-G6-03 sleep-blocks-minimum-baseline — PASS-today (fixable context).

  This baselines the primitive the core's task loop waits with (L15 C24,
  hi_timers_test.vs): (Thread/sleep ms) blocks via WASI poll_oneoff, which every
  host serves."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g6-03-sleep-blocks-minimum-baseline
  (testing "Thread/sleep blocks via WASI poll_oneoff for at least the requested ms"
    (let [t0 (System/currentTimeMillis)]
      (Thread/sleep 150)
      (let [dt (- (System/currentTimeMillis) t0)]
        (is (>= dt 150))
        (is (< dt 5000))))))
