(ns l09-cc-wait-03
  "L09 CC-WAIT-03 (mesh leg of test/core-census/cc_wait_03_test.vs, all cross-thread: it lives in test-xfail/core-census):
   `wait-any` blocks until the first member settles. f1 sleeps 30 s, f2 sleeps 200 ms then yields :b; (wait-any ws) on
   main answers the [f2 :b] pair after at least 150 ms and well inside 5 s (called directly on main as the file says: a
   wait-any run inside a worker future is the L13 row l13-c10-wait-any-by-time's business; the harness's own timeout is the watchdog). Prints `cc-wait-03: PASS` or
   `cc-wait-03: FAIL <labels>`. Run with --workers 3."
  (:require [vs.thread :refer [worker-id]]))

(when (zero? (worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))]
    (let [f1 (future (Thread/sleep 30000) :a)
          f2 (future (Thread/sleep 200) :b)
          ws (waitable-set [f1 f2])
          t0 (System/currentTimeMillis)
          v (wait-any ws)
          dt (- (System/currentTimeMillis) t0)]
      (chk "pair" (= 2 (count v)))
      (chk "first-settled-won" (= :b (second v)))
      (chk "blocked" (>= dt 150))
      (chk "bounded" (< dt 5000)))
    (println "cc-wait-03:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
